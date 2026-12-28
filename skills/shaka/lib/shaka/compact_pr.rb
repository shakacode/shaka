# frozen_string_literal: true

require_relative 'compact_reports'
require_relative 'description_state'
require_relative 'merge_description_gate'
require_relative 'pr_record_report/not_verified'
require_relative 'public_comments'

module Shaka
  # An index into a stable open PR, never a substitute for handoff or merge.
  class CompactPr
    include CompactReports

    DECISIONS = %w[CHANGES_REQUESTED APPROVED].freeze
    DESCRIPTION = /^\*\*(?:Recommendation:|No\ recommendation|Draft:|Next:|Merge\ limitations:|
                          Checkpoint\ on\ verification:|Setup\ gaps:|Validation\ and\ review:)/x

    def self.read(github, seam_required_checks: nil, expected_head: nil)
      first = github.snapshot
      packet = PublicComments::Reader.new(github).call(expected_head: expected_head || first['headRefOid'])
      checks = all_checks(github)
      pull = Status.new(github, seam_required_checks:, include_body: true).call
      verify_read(first, pull, packet)
      new(pull, packet).report(github.repository, github.number, checks)
    end

    def self.all_checks(github)
      github.checks
    rescue Error
      nil
    end

    def self.verify_read(first, pull, packet)
      keys = %w[state headRefOid baseRefName]
      return if pull.values_at(*keys) == first.values_at(*keys) && pull['headRefOid'] == packet['head']

      raise Error, 'PR changed during compact read. Retry.'
    end

    def initialize(pull, packet)
      @pull = pull
      @packet = packet
      @head = pull.fetch('headRefOid')
    end

    def report(repo, number, checks)
      url = "https://github.com/#{repo}/pull/#{number}"
      status.merge(discussion, reports(@packet.fetch('issue_comments')),
                   'url' => url,
                   'fullDiscussion' => "shaka comments #{repo} #{number} --head #{@head}",
                   'description' => description(repo, url), 'checks' => check_list(checks),
                   'scope' => 'Inline draft status unknown. Published risk levels and excerpts may be incomplete. ' \
                              'Read fullDiscussion before acting. No merge authority.')
    end

    private

    def status
      @pull.slice('headRefOid', 'baseRefName', 'state', 'isDraft', 'isInMergeQueue', 'mergeStateStatus',
                  'reviewDecision', 'requiredChecksSource', 'requiredChecksUnavailable')
           .merge('requiredChecks' => check_list(@pull['requiredChecks']))
    end

    def description(repo, url)
      return { 'status' => 'withheld' } unless same_repository?(repo)

      body = @pull['body'].to_s
      warning = MergeDescriptionGate.warning_blocker(body)
      shape = warning == MergeDescriptionGate::WARNING_MALFORMED ? :malformed : DescriptionState.read(body)
      facts = { 'status' => shape, 'mergeWarning' => !warning.nil?,
                'decisionsListed' => MergeDescriptionGate.open_decisions?(body) }
      return facts unless shape == :recognized

      region = DescriptionState.visible_region(body.gsub("\r\n", "\n"))
      facts.merge(description_claims(body, region, url))
    end

    def description_claims(body, region, url)
      wip = Handoff::WipNote
      note = "#{Publishing::OPEN_MARK}#{region}#{Publishing::CLOSE_MARK}" if region.scan(wip::NOTE).one?
      head = wip.head(wip.revision(note))[LocalReviewEvidence::SHA]
      claims = prose(body, visible: region, url:) do |text|
        { 'wipNextAction' => excerpt(wip.value(note, 'next_action')), 'notVerified' => verification_gaps(text),
          'unboundExcerpts' => sample(text.lines.grep(DESCRIPTION)) { |line| excerpt(line) } }
      end
      claims.merge('wipHead' => head, 'wipMatchesHead' => head && head == @head)
    end

    def same_repository?(repo)
      %w[headRepository baseRepository].all? do |key|
        @pull[key].is_a?(Hash) && repo.casecmp?(@pull[key]['nameWithOwner'].to_s)
      end
    end

    def verification_gaps(text)
      claims = PrRecordReport::NotVerified.read(Publishing::OPEN_MARK + text + Publishing::CLOSE_MARK)
      return if claims['status'] == 'UNKNOWN'

      sample(Array(claims['not_verified']).reject(&:empty?)) { |text| excerpt(text) }
    end

    def threads
      threads = @packet.fetch('review_threads').reject { |row| row['is_resolved'] }
      comments = @packet.fetch('inline_comments').group_by { |row| row['thread_id'] }
      admitted, others = threads.partition { |row| comments.key?(row['thread_id']) }
      sample(admitted + others) { |row| thread(row, comments[row['thread_id']]) }
    end

    def discussion
      excluded = @packet.fetch('excluded_interactions')
      withheld = sample(excluded) { |row| row.slice('kind', 'url', 'thread_id', 'trust', 'verification_unavailable') }
      { 'unresolvedThreads' => threads, 'reviews' => sample(reviews) { |row| review(row) },
        'withheld' => withheld.merge('unverified' => excluded.count { it['verification_unavailable'] }) }
    end

    def thread(row, comments)
      first = comments&.first.to_h
      summary = prose(first['body']) { |text| { 'firstAdmitted' => excerpt(text) } }
      row.merge(first.slice('url', 'author', 'path', 'line', 'commit_id'), summary, 'admitted' => Array(comments).size)
    end

    def reviews
      submitted = @packet.fetch('review_summaries').reject { it['state'] == 'PENDING' }
      recent = submitted.sort_by { |row| [row['created_at'].to_s, row['id']] }.reverse
      decisions, rest = recent.partition { DECISIONS.include?(it['state']) }
      ordered_decisions(decisions) + rest
    end

    def review(row)
      summary = prose(row['body']) { |text| { 'excerpt' => excerpt(text) } }
      row.slice('url', 'author', 'state', 'commit_id', 'created_at').merge(summary)
    end
  end
end
