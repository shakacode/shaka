# frozen_string_literal: true

require 'uri'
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

    # `same_repository` holds only when the branch is in this repository and, once evaluated, its author can
    # write here now.
    Pull = Data.define(:url, :author, :head, :same_repository, :open, :body)

    extend Verdict

    def initialize(github, exempt: DEFAULT_EXEMPT)
      @github = github
      @exempt = exempt
    end

    # Writes this PR's result on its newest commit. GitHub keeps one status per commit, so when two open PRs
    # share that commit, the PR whose run finishes last sets it; the guide says so.
    # `head` is the commit the triggering event names, when it names one, so a failed PR read can still
    # replace an earlier success on that commit with an error.
    def call(publish: false, target_url: nil, head: nil)
      pull = read_pull(head, publish, target_url)
      base = { 'head' => pull.head, 'context' => CONTEXT }
      return base.merge('basis' => 'closed', 'published' => false) unless pull.open

      result = evaluate(pull)
      published = publish == true && !current?(pull.head, result)
      write(pull.head, result, target_url) if published
      result.merge(base).merge('published' => published)
    end

    private

    # Each step reads only what it needs, so an exemption needs no read, a skip line needs only the author's
    # permission, and a listed user's checkpoint never waits on that permission.
    def evaluate(pull)
      outside = pull.with(same_repository: false)
      self.class.without_finish(outside, @exempt) || skipped(pull) || checkpointed(pull, outside)
    rescue Error => e
      failed(e)
    end

    def skipped(pull)
      return unless pull.same_repository && pull.body.match?(OVERRIDE) && writer?(pull.author)

      self.class.without_finish(pull, [])
    end

    def checkpointed(pull, outside)
      listed = listed_users
      result = self.class.finished(outside, attested(listed))
      return result if result['state'] == 'success' || !pull.same_repository || !writer?(pull.author)

      self.class.finished(pull, attested(listed + [pull.author.downcase]))
    end

    # A failed read must not leave an earlier success standing on this head.
    def failed(error)
      { 'state' => 'error', 'description' => "Could not check: #{error.message}"[0, DESCRIPTION_LIMIT],
        'basis' => 'error' }
    end

    def read_pull(event_head, publish, target_url)
      pull
    rescue Error => e
      begin
        write(event_head, failed(e), target_url) if publish && event_head && !current?(event_head, failed(e))
      rescue Error
        nil # The PR read's error explains the run; a refused status write would hide it.
      end
      raise e
    end

    def pull
      data = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
      head = data.dig('head', 'sha').to_s
      raise Error, 'PR head is unavailable.' unless head.match?(/\A[0-9a-f]{40}\z/)

      author = data.dig('user', 'login').to_s
      Pull.new(url: data['html_url'].to_s, author:, head:, open: data['state'] == 'open', body: body(data),
               same_repository: same_repository?(data))
    end

    # GitHub's web editor saves CRLF; the description markers are matched on LF.
    def body(data) = data['body'].to_s.gsub("\r\n", "\n")

    def same_repository?(data) = data.dig('head', 'repo', 'full_name') == data.dig('base', 'repo', 'full_name')

    # A branch in this repository does not prove its PR's author can write here: anyone who can read the
    # repository can open a PR from an existing branch, and access can be revoked later. GitHub answers `none`
    # for an app's bot account; a failed lookup becomes an error status rather than a guess.
    def writer?(login)
      return false if login.empty?
      return @writer if defined?(@writer)

      path = "repos/#{@github.repository}/collaborators/#{URI.encode_www_form_component(login)}/permission"
      @writer = %w[admin maintain write].include?(@github.api(path)['permission'])
    end

    # Checkpoints count from the default branch's trusted users, and from the author of a same-repository
    # branch, who already has write access. A fork's author can comment but not push, so theirs does not count.
    def listed_users
      trust = PublicComments::TrustConfig.new(@github, machine_path: nil)
      trust.load(base_oid: trust.default_base_oid)[:users].to_a
    end

    def attested(accounts) = PostImplementationEvidence.new(@github, accounts:).attested

    def write(head, result, target_url)
      fields = { state: result['state'], description: result['description'], context: CONTEXT,
                 target_url: }.compact
      post = -> { @github.api("repos/#{@github.repository}/statuses/#{head}", method: 'POST', fields:) }
      # One retry: a lost write would leave the earlier result, perhaps a success, on a head that now fails.
      begin
        post.call
      rescue Error
        post.call
      end
    end

    # GitHub accepts at most 1,000 statuses per commit and context, so an unchanged result is not written again.
    # The combined status holds each context's newest status, 100 contexts a page. A failed lookup must not
    # stop a changed result from being written.
    def current?(head, result)
      combined = @github.api("repos/#{@github.repository}/commits/#{head}/status?per_page=100")
      latest = Array(combined['statuses']).find { it['context'] == CONTEXT }
      latest && latest.values_at('state', 'description') == result.values_at('state', 'description')
    rescue Error
      false
    end
  end
end
