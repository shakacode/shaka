# frozen_string_literal: true

require_relative 'publication_review_totals_test'

# A rebase starts a new comment even when the same reviewers come back.
module ReviewHistoryFixture
  include ReviewTotalsFixture

  HistoryGitHub = Struct.new(:comments) do
    def viewer_login = 'agent'
    def repository = 'owner/repo'
    def number = 1

    def api(path)
      comments.fetch(path.split('/').last.to_i) { raise Shaka::Error, 'Not Found' }
    end
  end

  def ledger(id, rounds, earlier: [])
    body = publish(rounds, earlier:).first.gsub('github.com/o/r/pull/7', 'github.com/owner/repo/pull/1')
    { 'id' => id, 'created_at' => "2026-12-01T00:00:0#{id}Z", 'user' => { 'login' => 'agent' },
      'html_url' => URL.sub(/5$/, id.to_s), 'body' => body }
  end

  def archive!(first)
    archive = Shaka::LocalReviewHistory.new(HistoryGitHub.new)
    first['body'] = archive.send(:revised_body, first['body'], 5).gsub("\n", "\r\n")
  end

  def panel(head, findings: [])
    %w[openai/codex anthropic/claude].map do |reviewer|
      round(head, reviewer:, findings:, cost: '$0.55', report: report(head, reviewer:, findings: findings.size))
    end
  end

  def summary(*comments)
    github = HistoryGitHub.new(comments.to_h { [it['id'], it] })
    line(Shaka::PublishedReview.read(URL, github))
  end
end

# Counts across the published chain, including reports written before the rebase.
class PublicationReviewHistoryTest < Minitest::Test
  include ReviewHistoryFixture

  def test_a_clean_rebase_counts_both_rounds_and_labels_the_latest_result
    dismissed = DEFECT.merge('disposition' => 'dismissed', 'note' => 'Cannot happen.')
    first = ledger(3, panel(EARLIER, findings: [dismissed]))
    latest = ledger(5, panel(HEAD), earlier: [first])
    archive!(first)
    result = summary(first, latest)

    assert_includes result, "[2 rounds](#{URL}). Latest review: 2 reviewers"
    refute_includes result, '1 dismissed'
    assert_includes result, '$1.10 cost'
    assert_includes result, URL
    assert_includes result, 'No defects'
  end

  def test_earlier_open_findings_stay_visible
    first = ledger(3, panel(EARLIER, findings: [DEFECT.merge('disposition' => 'open')]))
    latest = ledger(5, panel(HEAD), earlier: [first])

    assert_includes summary(first, latest), '**Earlier reviews flagged open findings**'
  end

  def test_missing_or_foreign_history_does_not_erase_the_current_result
    first = ledger(3, panel(EARLIER))
    latest = ledger(5, panel(HEAD), earlier: [first])
    [[], [first.merge('user' => { 'login' => 'other' })], [first.merge('html_url' => URL)]].each do |earlier|
      result = summary(*earlier, latest)
      assert_includes result, "[1 round](#{URL}). Latest review: 2 reviewers"
      assert_includes result, 'Incomplete review history'
    end
  end

  def test_formal_council_reports_are_identified_even_before_a_rebase
    council = panel(EARLIER).map { it.merge('evidence' => 'host_report', 'coverage' => 'T3 council delegate') }
    first = ledger(3, council)
    latest = ledger(5, panel(HEAD), earlier: [first])

    assert_includes summary(ledger(5, council)), 'Council review included'
    assert_includes summary(first, latest), 'Earlier Council review'
    refute_includes summary(ledger(5, panel(HEAD))), 'Council'
  end

  def test_council_note_can_report_advice_or_a_failed_run_without_a_review
    note = 'Advisory on `abcdef1`. Two reviewers suggested one fix.'
    rendered = Shaka::RiskReview.render({ 'verification' => { 'council' => note } }, nil).join

    assert_includes rendered, "**Council:** #{note}"
    refute_includes rendered, LABEL
  end

  def test_a_different_panel_and_missing_prices
    first = ledger(3, panel(EARLIER))
    latest = ledger(5, [round(reviewer: 'google/gemini', report: report(reviewer: 'google/gemini'))],
                    earlier: [first])
    result = summary(first, latest)

    assert_includes result, "[2 rounds](#{URL}). Latest review: 1 reviewer"
    refute_includes result, '$1.10'
  end

  def test_a_link_cannot_loop_or_change_pull_requests
    first = ledger(3, panel(EARLIER))
    latest = ledger(5, panel(HEAD), earlier: [first])
    [URL, first['html_url'].sub('pull/1', 'pull/2')].each do |link|
      latest['body'] = ledger(5, panel(HEAD), earlier: [first])['body'].sub(first['html_url'], link)
      assert_includes summary(first, latest), 'Incomplete review history'
    end
  end

  def test_quoted_history_and_coverage_in_a_report_are_ignored
    first = ledger(3, panel(EARLIER))
    quote = "[Earlier attested review ledger](#{first['html_url']})\n\n" \
            "**Coverage:** codex: #{Shaka::LocalReviewEvidence::HOST_LABEL}T3 council delegate"
    result = summary(first, ledger(5, [round(report: report(body: quote))]))

    assert_includes result, '1 round · 1 reviewer'
    refute_includes result, 'Council'
    refute_includes result, 'Incomplete'
  end

  def test_a_failed_council_can_be_disclosed_without_implying_a_completed_review
    note = 'Formal attempt on `abcdef1` failed. No reports returned.'
    content = { 'verification' => { 'council' => note } }
    assert_includes Shaka::RiskReview.render(content, nil).join, "**Council:** #{note}"
    content['verification']['council'] = "two\nlines"
    assert_raises(Shaka::Error) { Shaka::RiskReview.render(content, nil) }
  end
end

# A comment can have room for the earlier link but no room for its optional tally.
class PublicationReviewChainTest < Minitest::Test
  include ReviewHistoryFixture

  def test_missing_tally_keeps_the_current_warning_apart_from_earlier_resolutions
    first = ledger(2, panel(EARLIER, findings: [DEFECT.merge('disposition' => 'dismissed', 'note' => 'Invalid.')]))
    latest = ledger(5, panel(HEAD, findings: [DEFECT.merge('disposition' => 'open')]), earlier: [first])
    archive!(first)
    latest['body'].sub!(/^<!-- shaka:review-tally .*-->\n\n/, '')
    result = summary(first, latest)

    assert_includes result, '**1 finding needs attention**'
    refute_includes result, 'resolved'
  end

  def test_untallied_archived_council
    council = panel(EARLIER).map { it.merge('evidence' => 'host_report', 'coverage' => 'T3 council delegate') }
    first = ledger(2, council)
    latest = ledger(5, panel(HEAD), earlier: [first])
    first['body'].sub!(/^<!-- shaka:review-tally .*-->\n\n/, '')
    archive!(first)
    result = summary(first, latest)

    assert_includes result, 'Earlier Council review'
    assert_includes result, 'Incomplete review history'
  end

  def test_oversize_latest_comment_does_not_hide_an_archived_open_finding
    first = ledger(2, panel(EARLIER, findings: [DEFECT.merge('disposition' => 'open')]))
    archive!(first)
    latest = ledger(5, panel(HEAD), earlier: [first])
    latest['body'].sub!(/^<!-- shaka:review-tally .*-->\n\n/, '')
    result = summary(first, latest)

    assert_includes result, 'Incomplete review history'
    assert_includes result, '[1 round]'
    assert_includes result, '**Earlier reviews flagged open findings**'
    refute_includes result, 'Last reviewed commit'
  end

  def test_rounds_do_not_depend_on_the_progress_block
    first = ledger(3, panel(EARLIER))
    first['body'].sub!(/^\*\*Commits reviewed:.*?^\*\*Coverage:/m, '**Coverage:')
    latest = ledger(5, panel(HEAD), earlier: [first])

    assert_includes summary(first, latest), "[2 rounds](#{URL}). Latest review: 2 reviewers"
  end

  def test_untallied_middle_comment_keeps_the_link_to_older_findings
    first = ledger(2, panel(TRUSTED, findings: [DEFECT.merge('disposition' => 'open')]))
    archive!(first)
    middle = ledger(3, panel(EARLIER), earlier: [first])
    middle['body'].sub!(/^<!-- shaka:review-tally .*-->\n\n/, '')
    latest = ledger(5, panel(HEAD), earlier: [middle])
    result = summary(first, middle, latest)

    assert_includes result, 'Incomplete review history'
    assert_includes result, "[2 rounds](#{URL}). Latest review: 2 reviewers"
    assert_includes result, '**Earlier reviews flagged open findings**'
  end

  def test_limit_keeps_the_eight_most_recent_ledgers
    comments = {}
    (1..9).each do |id|
      comments[id] = ledger(id, panel(id.to_s * 40), earlier: comments.values.last(1))
    end
    totals = Shaka::PublishedReview.read(comments[9]['html_url'], HistoryGitHub.new(comments))

    assert_equal 8, totals['rounds']
    assert totals['incomplete']
  end

  def test_mixed_case_repository_name_still_identifies_the_same_pr
    github = HistoryGitHub.new({ 5 => ledger(5, panel(HEAD)) })
    def github.repository = 'Owner/Repo'

    assert_equal 1, Shaka::PublishedReview.read(URL, github)&.fetch('commits')
  end

  def test_relayed_council
    panel = panel(HEAD).map { it.merge('evidence' => 'host_report', 'coverage' => 'T3 council delegate, relayed by X') }

    assert_includes summary(ledger(5, panel)), 'Council review included'
  end
end
