# frozen_string_literal: true

require_relative 'comment'
require_relative 'attention'
require_relative 'comment_part'
require_relative 'commit_section'
require_relative 'public_triage'
require_relative 'setup_notices'

module Shaka
  # The helper-written marker under the title, naming the final batch's reviewers and
  # their companies for the hosted review to read.
  class LocalReviewMarker
    def initialize(rounds) = @rounds = rounds

    def to_s
      providers = " PROVIDERS #{companies}" if @rounds.any?(&:modern_attestation?)
      "<!-- shaka:local-reviewers #{head} #{reviewers}#{providers} -->"
    end

    private

    def head = @rounds.last.head

    def reviewers = @rounds.map(&:reviewer).uniq.join(' ')

    def companies = @rounds.filter_map(&:reviewer_provider).uniq.join(' ')
  end

  # The whole review loop in one comment: the current outcome once, a row per reviewed commit, one
  # disclosure for findings and execution metadata, and each commit's reports collapsed beneath it.
  # When GitHub's size limit cannot hold every report, the oldest commits' reports move into
  # continuation comments. The main comment closes with a v2 attestation when its final batch has one.
  class LocalReviewLoopComment < LocalReviewComment
    LIMIT = 65_536
    # Cleanup wraps a continuation in an archive disclosure, so it must fit with room to spare.
    ARCHIVE_ROOM = 2_000
    # Keyed by the ledger's first reviewed commit and its identity, so the same loop republishes in
    # place while a fresh ledger gets its own comment, even from the same commit. A ledger written
    # before identities existed, or a host review's content file, falls back to its first report.
    LOOP_KEY = 'local-review-loop'
    LEDGER_ID = /\A[0-9a-f]{12}\z/
    FINDINGS = 'Findings, assessments, and execution metadata'

    def initialize(content, subject: ->(_) { 'Commit subject unavailable.' }, usage_url: nil, **)
      super(content, **)
      @ledger_id = content['id']
      raise Error, 'Local review ledger id must be 12 hexadecimal characters.' unless
        @ledger_id.nil? || @ledger_id.to_s.match?(LEDGER_ID)

      @usage_url = usage_url
      @provider_coverage = content['provider_coverage']
      @commits = @rounds.chunk(&:batch).map { |_, rounds| LocalReviewCommitSection.new(rounds, subject, @links) }
      @attention = LocalReviewAttention.new(@rounds, @links, assessments: @assessment_view)
      @history = @assessment_view.history
    end

    def render = parts.first.body

    # This ledger's reports of one commit, which a comment it replaces must contain.
    def reports(head) = @rounds.select { |round| round.head == head }.map(&:published_report)

    def key = "#{LOOP_KEY}-#{@rounds.first.head[0, 12]}-#{@ledger_id || @rounds.first.report_digest[0, 12]}"

    # The main comment first, keeping the newest commits' reports that fit; the rest follow, oldest first.
    # Moved reports stay whole in those comments, so history lines shorten only when the newest commit's
    # reports alone leave too little room.
    def parts
      (0...@commits.size).each do |moved|
        main = main_part(moved)
        next if main.size > LIMIT && moved < @commits.size - 1

        return [fitted(main, moved), *earlier_parts(@commits.take(moved))].each { |part| check_size!(part) }
      end
    end

    private

    def fitted(main, moved) = main.size > LIMIT ? main_part(moved, history_levels(main.size - LIMIT)) : main

    def history_levels(excess) = LocalReviewPublicTriage.fit(@history, excess)

    def main_part(moved, levels = {})
      shown = @commits.drop(moved)
      blocks = [*header, commit_table(continuations(@commits.take(moved))), findings(levels), *shown.map(&:to_s),
                final_attestation]
      LocalReviewCommentPart.new(key, "#{blocks.join("\n\n")}\n", final_attestation,
                                 [FINDINGS, *shown.flat_map(&:summaries)], reports_of(shown))
    end

    def header
      [TITLE, reviewers_marker, "**Reviewed revision:** #{@links.commit(@rounds.last.head)}", *@attention.visible,
       *@assessment_view.unavailable, coverage, usage_link,
       *LocalReviewSetupNotices.lines(final_rounds, @provider_coverage), *fallback_notice,
       *settings_notice,
       *LocalReviewBound.new(@rounds, @max_rounds, budget: @task_budget).lines,
       *LocalReviewBudget.notice(@task_budget, completed: @rounds.size)]
    end

    # Helper-written right under the title, where the hosted review reads which companies reviewed
    # this commit; a line a reviewer's report imitates further down does not count.
    def reviewers_marker = LocalReviewMarker.new(final_rounds).to_s

    def final_rounds = @rounds.select { |round| round.batch == @rounds.last.batch }

    def final_attestation = (final_rounds.reverse.find(&:modern_attestation?) || @rounds.last).attestation

    # Which continuation holds each moved commit section's reports.
    def continuations(moved)
      earlier_groups(moved).each.with_index.with_object({}.compare_by_identity) do |(group, index), notes|
        group.each { |commit| notes[commit] = "reports in earlier comment #{index + 1}" }
      end
    end

    def earlier_parts(moved)
      earlier_groups(moved).each_with_index.map { |group, index| earlier_part(group, index + 1) }
    end

    # Packs the oldest commits into as few continuation comments as the limit allows, in ledger order.
    def earlier_groups(moved)
      moved.each_with_object([]) do |commit, groups|
        if groups.empty? || earlier_part(groups.last + [commit], groups.size).size > LIMIT - ARCHIVE_ROOM
          groups << [commit]
        else
          groups.last << commit
        end
      end
    end

    def earlier_part(group, number)
      attestation = @rounds.reverse.find { |round| round.head == group.last.head }.attestation
      blocks = ["#{TITLE} · earlier commits (#{number})",
                'Reports for earlier reviewed commits. The current outcome and findings are in the main ' \
                'Local Adversarial Review comment.',
                *group.map(&:to_s), attestation]
      LocalReviewCommentPart.new("#{key}-#{number}", "#{blocks.join("\n\n")}\n", attestation,
                                 group.flat_map(&:summaries), reports_of(group))
    end

    def reports_of(commits) = commits.flat_map(&:rounds).map(&:published_report)

    def check_size!(part)
      return if part.size <= (part.key == key ? LIMIT : LIMIT - ARCHIVE_ROOM)

      raise Error, "Review comment #{part.key} exceeds GitHub’s 65536-character limit even with one commit's " \
                   'reports; shorten its reports.'
    end

    def commit_table(notes)
      rows = @commits.map do |commit|
        findings = commit.rounds.map { |round| "#{round.reviewer}: #{round.finding_count}" }.join(' · ')
        findings += " · #{notes[commit]}" if notes.key?(commit)
        line([commit.link, findings])
      end
      ['**Reviewed commits:**', [line(%w[Commit Findings]), line(%w[--- ---]), *rows].join("\n")].join("\n\n")
    end

    def findings(levels)
      ["<details>\n<summary>#{FINDINGS}</summary>", *@attention.details,
       *@history.flat_map { |section| section.render(levels) }, *@assessment_view.triage_attribution,
       '### Execution metadata', table, '</details>'].join("\n\n")
    end

    def coverage
      groups = final_rounds.group_by { |round| round.value('coverage') || 'UNKNOWN; see evidence.' }
      "**Coverage:** #{groups.map { |text, grouped| "#{grouped.map(&:reviewer).join(', ')}: #{text}" }.join(' · ')}"
    end

    def usage_link
      return 'Usage and attribution: see the PR description.' unless @usage_url

      "[Usage and attribution](#{@usage_url}) in the PR description."
    end
  end
end
