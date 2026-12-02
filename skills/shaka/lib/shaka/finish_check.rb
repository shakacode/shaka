# frozen_string_literal: true

require_relative 'error'
require_relative 'github'
require_relative 'configuration/trust_config'
require_relative 'post_implementation/evidence'
require_relative 'publication/managed_region'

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
    OVERRIDE = /^Shaka: skip [—–-] *(\S[^\n]*?)[ \t]*\r?$/

    Pull = Data.define(:url, :author, :head, :same_repository, :body)

    def self.finish_prompt(url) = "/shaka Finish #{url}"

    # The status for one PR head. `attested` is the newest counted checkpoint's head and state, or nil.
    def self.decide(pull, attested:, exempt: DEFAULT_EXEMPT)
      override = pull.body.to_s[OVERRIDE, 1]
      passed = passing_without_finish(pull, override, exempt)
      return passed if passed

      missing = missing(pull, attested)
      return status('success', "Shaka finished #{pull.head[0, 7]}.", 'finished') if missing.empty?

      note = override ? 'Skip line ignored on fork PRs. ' : ''
      status('failure', "#{note}#{missing.join(' and ')} for #{pull.head[0, 7]}. Run " \
                        "#{finish_prompt(pull.url)}", 'missing', missing)
    end

    def self.passing_without_finish(pull, override, exempt)
      if exempt.any? { it.casecmp?(pull.author) }
        status('success', "Exempt: opened by #{pull.author}.", 'exempt')
      elsif override && pull.same_repository
        status('success', "Skipped: #{override}", 'override')
      end
    end

    def self.missing(pull, attested)
      checkpoint = if attested.nil? then 'No checkpoint'
                   elsif attested['head'] != pull.head then "Stale checkpoint from #{attested['head'][0, 7]}"
                   elsif !PostImplementationEvidence::PASSING.include?(attested['state'])
                     "Checkpoint #{attested['state'].tr('_', ' ')}"
                   end
      return [checkpoint].compact if Publishing.managed_region(pull.body)

      checkpoint ? [checkpoint, 'no Shaka description'] : ['No Shaka description']
    end

    def self.status(state, description, basis, missing = [])
      { 'state' => state, 'description' => description[0, DESCRIPTION_LIMIT], 'basis' => basis,
        'missing' => missing }.reject { |_, value| value == [] }
    end

    private_class_method :passing_without_finish, :missing, :status

    # `sibling` builds a client for another PR in the same repository.
    def initialize(github, exempt: DEFAULT_EXEMPT, sibling: ->(number) { GitHub.new(github.repository, number) })
      @github = github
      @exempt = exempt
      @sibling = sibling
    end

    def call(publish: false, target_url: nil)
      pull = read_pull
      result = shared_head(pull, evaluate(pull))
      write(pull.head, result, target_url) if publish
      result.merge('head' => pull.head, 'context' => CONTEXT, 'published' => publish == true)
    end

    # This PR's own result, before other PRs on the same commit are considered.
    def verdict
      pull = read_pull
      [pull.head, evaluate(pull)]
    end

    private

    def evaluate(pull)
      self.class.decide(pull, attested: attested(pull), exempt: @exempt)
    rescue Error => e
      failed(e)
    end

    # A failed read must not leave an earlier success standing on this head.
    def failed(error)
      { 'state' => 'error', 'description' => "Could not check: #{error.message}"[0, DESCRIPTION_LIMIT],
        'basis' => 'error' }
    end

    # A status belongs to a commit, not a PR, so another open PR on the same commit, such as one carrying a
    # skip line, would share it. Show success only when every open same-repository PR on this commit passes.
    # A fork's PR cannot lend a success, since its skip line is ignored, and counting it would let anyone hold
    # a teammate's PR at failure; its own run still checks the same-repository PRs before it passes.
    def shared_head(pull, result)
      return result unless result['state'] == 'success'

      shared_pulls(pull.head).each do |number|
        head, other = self.class.new(@sibling.call(number), exempt: @exempt, sibling: @sibling).verdict
        next if head != pull.head || other['state'] == 'success'

        return other.merge('description' => "PR ##{number}: #{other['description']}"[0, DESCRIPTION_LIMIT],
                           'shared_with' => number)
      end
      result
    rescue Error => e
      failed(e)
    end

    def shared_pulls(head)
      pulls = @github.api("repos/#{@github.repository}/commits/#{head}/pulls?per_page=100", expected: Array)
      pulls.filter_map do |entry|
        next unless entry['state'] == 'open' && entry.dig('head', 'sha') == head && entry['number'] != @github.number

        entry['number'] if entry.dig('head', 'repo', 'full_name') == @github.repository
      end
    end

    def read_pull
      data = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
      head = data.dig('head', 'sha')
      raise Error, 'PR head is unavailable.' unless head.is_a?(String) && head.match?(/\A[0-9a-f]{40}\z/)

      Pull.new(url: data['html_url'].to_s, author: data.dig('user', 'login').to_s, head:,
               same_repository: data.dig('head', 'repo', 'full_name') == data.dig('base', 'repo', 'full_name'),
               body: data['body'].to_s)
    end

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
