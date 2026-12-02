# frozen_string_literal: true

require_relative 'error'
require_relative 'github'
require_relative 'configuration/trust_config'
require_relative 'post_implementation/evidence'
require_relative 'publication/managed_region'
require_relative 'finish_check/verdict'

module Shaka
  # Sets the shaka/evidence commit status that a repository can require before any merge, including a click on
  # GitHub's merge button. It reads only GitHub API data: the PR, its comments, and the default branch's trusted
  # actors. It proves a checkpoint and description exist for the head, not that the checkpoint was careful.
  class FinishCheck
    CONTEXT = 'shaka/evidence'
    # GitHub rejects a longer commit status description.
    DESCRIPTION_LIMIT = 140
    DEFAULT_EXEMPT = ['dependabot[bot]'].freeze
    # A whole line with a non-empty reason; a hyphen or en dash stands in for the em dash people rarely type.
    OVERRIDE = /^Shaka: skip [—–-] *(\S[^\n]*?)[ \t]*$/

    Pull = Data.define(:url, :author, :head, :same_repository, :open, :body)

    extend Verdict

    # `sibling` builds a client for another PR in the same repository.
    def initialize(github, exempt: DEFAULT_EXEMPT, sibling: ->(number) { GitHub.new(github.repository, number) })
      @github = github
      @exempt = exempt
      @sibling = sibling
    end

    # GitHub keeps one status per commit, not per PR, so the status covers the open PRs whose newest commit
    # this is (see commit_results): it shows the first failure among them, else success. Every run reaches the same
    # answer whichever PR triggered it, so the order runs finish in cannot change the result.
    def call(publish: false, target_url: nil)
      pull = read_pull
      results = commit_results(pull)
      base = { 'head' => pull.head, 'context' => CONTEXT }
      return base.merge('basis' => 'no_open_pr', 'published' => false) if results.empty?

      result = chosen(results)
      write(pull.head, result, target_url) if publish
      result.merge(base).merge('published' => publish == true)
    end

    # This PR as read now, with its own result.
    def verdict
      pull = read_pull
      [pull, evaluate(pull)]
    end

    private

    # When a same-repository PR has this commit as its head, only same-repository PRs decide it, so a fork's PR
    # on the same commit cannot hold a teammate's PR at failure; it shares their result instead.
    def commit_results(pull)
      own = pull.open ? [[@github.number, evaluate(pull), pull.same_repository]] : []
      results = own + shared_pulls(pull.head).filter_map { |number| sibling_result(number, pull.head) }
      results.any?(&:last) ? results.select(&:last) : results
    rescue Error => e
      [[@github.number, failed(e), true]]
    end

    def sibling_result(number, head)
      other, result = self.class.new(@sibling.call(number), exempt: @exempt, sibling: @sibling).verdict
      [number, result, other.same_repository] if other.open && other.head == head
    end

    # The first failure among the PRs, else the first success, naming the PR when it is not this one.
    def chosen(results)
      number, result = results.find { |_, entry| entry['state'] != 'success' } || results.first
      return result if number == @github.number

      result.merge('description' => "PR ##{number}: #{result['description']}"[0, DESCRIPTION_LIMIT],
                   'shared_with' => number)
    end

    def evaluate(pull)
      self.class.without_finish(pull, @exempt) || self.class.finished(pull, attested(pull))
    rescue Error => e
      failed(e)
    end

    # A failed read must not leave an earlier success standing on this head.
    def failed(error)
      { 'state' => 'error', 'description' => "Could not check: #{error.message}"[0, DESCRIPTION_LIMIT],
        'basis' => 'error' }
    end

    def shared_pulls(head)
      pulls = @github.api("repos/#{@github.repository}/commits/#{head}/pulls?per_page=100", expected: Array)
      pulls.filter_map do |entry|
        entry['number'] if entry['state'] == 'open' && entry.dig('head', 'sha') == head &&
                           entry['number'] != @github.number
      end
    end

    def read_pull
      data = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
      head = data.dig('head', 'sha').to_s
      raise Error, 'PR head is unavailable.' unless head.match?(/\A[0-9a-f]{40}\z/)

      Pull.new(url: data['html_url'].to_s, author: data.dig('user', 'login').to_s, head:,
               same_repository: same_repository?(data), open: data['state'] == 'open',
               body: body(data))
    end

    # GitHub's web editor saves CRLF; the description markers are matched on LF.
    def body(data) = data['body'].to_s.gsub("\r\n", "\n")

    def same_repository?(data) = data.dig('head', 'repo', 'full_name') == data.dig('base', 'repo', 'full_name')

    # Checkpoints count from the default branch's trusted users, and from the author of a same-repository
    # branch, who already has write access. A fork's author can comment but not push, so theirs does not count.
    def attested(pull)
      trust = PublicComments::TrustConfig.new(@github, machine_path: nil)
      accounts = trust.load(base_oid: trust.default_base_oid)[:users].to_a
      accounts << pull.author.downcase if pull.same_repository
      PostImplementationEvidence.new(@github, accounts:).attested
    end

    def write(head, result, target_url)
      fields = { state: result['state'], description: result['description'], context: CONTEXT,
                 target_url: }.compact
      @github.api("repos/#{@github.repository}/statuses/#{head}", method: 'POST', fields:)
    end
  end
end
