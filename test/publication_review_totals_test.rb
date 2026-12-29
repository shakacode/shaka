# frozen_string_literal: true

require_relative 'local_review_commit_publish_test'
require_relative 'publication_risk_review_test'
require 'shaka/local_review/published_review'

module PublishedReviewFixture
  include LocalReviewCommentFixture

  # The comments `review publish` posts for these rounds, as GitHub stores them, main comment first.
  def publish(rounds, earlier: [])
    github = LocalReviewCommitPublishTest::Timeline.new
    github.define_singleton_method(:issue_comments) { earlier }
    Shaka::LocalReviewPublisher.new({ 'id' => 'a' * 12, 'rounds' => rounds }, github, 'o/r').publish
    github.replies.map { |key, body| "<!-- shaka:reply:#{key} -->\n#{body}" }
  end

  # An earlier ledger's comment, which the new one links.
  def prior
    { 'id' => 3, 'created_at' => '2026-12-01T00:00:00Z', 'user' => { 'login' => 'agent' },
      'body' => "<!-- shaka:reply:local-review-loop-#{'b' * 12}-#{'c' * 12} -->\n#{File.read(report(EARLIER))}" }
  end
end

# Reads a published review back as the description command does, and renders its line.
module ReviewTotalsFixture
  include PublishedReviewFixture

  URL = 'https://github.com/owner/repo/pull/1#issuecomment-5'
  LABEL = '**Linked code review:**'
  ONE_COMMIT = "[1 round · 1 reviewer](#{URL}).".freeze
  DEFECT = NIT.merge('id' => 'D1', 'class' => 'defect', 'summary' => 'Lost writes').freeze
  FIXED = DEFECT.merge('disposition' => 'fixed', 'commit' => HEAD).freeze

  FakeGitHub = Struct.new(:comment) do
    def number = 1
    def viewer_login = 'agent'
    def repository = 'owner/repo'

    def api(path)
      raise Shaka::Error, 'Not Found' unless comment && path == "repos/owner/repo/issues/comments/#{comment['id']}"

      comment
    end
  end

  # Two reviewers report one defect, which is fixed; the fix commit gets a nit.
  def loop_rounds
    [round(EARLIER, findings: [FIXED], cost: '$0.50'),
     round(EARLIER, reviewer: 'anthropic/claude', report: report(EARLIER, reviewer: 'anthropic/claude'),
                    findings: [FIXED], cost: '$0.25'),
     round(cost: '$0.10')]
  end

  def comment(rounds, login: 'agent')
    { 'id' => 5, 'html_url' => URL, 'user' => { 'login' => login }, 'body' => publish(rounds).first }
  end

  def read(comment, url: URL) = Shaka::PublishedReview.read(url, FakeGitHub.new(comment))

  def line(totals, head: HEAD, **changes)
    pull = { 'head' => { 'sha' => head }, 'shaka_review' => totals }
    Shaka::RiskReview.render({ 'review' => URL }.merge(changes), pull).join[/^\*\*Linked code review:.*$/]
  end
end

# A reader deciding how carefully to review could not see how much review a PR had already had, or what became of
# the findings, without opening the review comment.
class PublicationReviewTotalsTest < Minitest::Test
  include ReviewTotalsFixture

  def test_the_section_shows_what_the_published_review_did_and_links_it
    assert_equal "#{LABEL} 1 defect or risk, resolved: 1 fixed. 1 nit. " \
                 "[2 rounds · 2 reviewers](#{URL}). $0.85 cost.",
                 line(read(comment(loop_rounds)))
  end

  def test_findings_that_need_attention_come_first
    findings = [NIT, FIXED.merge('id' => 'D2'), DEFECT.merge('disposition' => 'open')]
    rounds = [round(EARLIER, findings:, report: report(EARLIER, findings: 3)),
              round(findings: [], report: report(findings: 0))]

    assert line(read(comment(rounds))).start_with?(
      "#{LABEL} **1 finding needs attention**. 2 defects and risks: 1 open, 1 fixed. 1 nit. ["
    )
  end

  def test_a_nit_waiting_for_a_decision_needs_attention
    nit = NIT.merge('disposition' => 'decision_needed', 'note' => 'Rename it or keep it?')

    assert line(read(comment([round(findings: [nit])]))).start_with?(
      "#{LABEL} **1 finding needs attention**. No defects or risks found. 1 nit. ["
    )
  end

  def test_settled_findings_say_all_resolved_and_keep_dismissals_visible
    dismissed = DEFECT.merge('id' => 'R1', 'class' => 'risk', 'disposition' => 'dismissed', 'note' => 'Cannot happen.')
    rounds = [round(EARLIER, findings: [dismissed, FIXED], report: report(EARLIER, findings: 2)),
              round(findings: [], report: report(findings: 0))]

    assert line(read(comment(rounds))).start_with?(
      "#{LABEL} 2 defects and risks, all resolved: 1 fixed, 1 dismissed. ["
    )
  end

  # Relabeling a defect as a nit does not settle it, so the line must not call the review resolved.
  def test_a_defect_later_called_a_nit_still_needs_attention
    rounds = [round(EARLIER, findings: [DEFECT]), round(findings: [DEFECT.merge('class' => 'nit')])]

    assert_includes line(read(comment(rounds))), '**1 finding needs attention**. 1 defect or risk: 1 unassessed. ['
  end

  # A repository can lower max_sentence_words, and the author cannot shorten this line.
  def test_every_outcome_together_still_reads_as_short_sentences
    counts = Shaka::LocalReviewFinding::DISPOSITIONS.to_h { [it, 2] }
    totals = { 'commits' => 3, 'reviewers' => 2, 'findings' => counts, 'nits' => 2, 'pending' => 2, 'head' => HEAD,
               'cost' => '$0.42 API-equivalent estimate (partial)' }
    [totals, totals.merge('previous' => URL)].each do |review|
      html = "<p>#{line(review, head: 'd' * 40).gsub(/\*\*|\[|\]\([^)]*\)/, '')}</p>"

      sentences = Shaka::VisibleProse.new(html).paragraphs.flatten
      assert_operator sentences.map { Shaka::VisibleProse.words(it) }.max, :<=, 17
    end
  end

  def test_a_clean_review_says_so
    rounds = [round(findings: [], report: report(findings: 0))]

    assert_equal "#{LABEL} No defects or risks found. #{ONE_COMMIT}", line(read(comment(rounds)))
  end

  def test_an_attention_table_after_the_outcome_keeps_the_totals_readable
    body = comment([round(findings: [DEFECT.merge('disposition' => 'open')])])['body']

    assert_equal 1, Shaka::LocalReviewEvidence.pending_count(body)
    assert_equal 1, Shaka::LocalReviewTally.read(body.gsub("\n", "\r\n"))['pending']
    assert_includes body, " -->\n\n| Finding | Status | Reported by |"
  end

  def test_a_review_of_an_earlier_commit_names_it
    assert line(read(comment(loop_rounds)), head: 'd' * 40).end_with?(' Last reviewed commit `aaaaaaa`.')
  end

  def test_a_small_estimate_is_not_read_as_a_tag
    totals = read(comment(loop_rounds))

    assert_includes line(totals.merge('cost' => '<$0.01 estimated')), ' &lt;$0.01 estimated.'
    assert_includes line(totals.merge('cost' => '$0.42+ estimated')), ' $0.42+ estimated.'
  end
end

# Totals are shown only when this account's own review comment supplies well-formed ones.
class PublicationReviewTotalsSourceTest < Minitest::Test
  include ReviewTotalsFixture

  def test_only_this_accounts_comment_supplies_totals
    assert_nil read(comment(loop_rounds, login: 'other'))
    assert_nil read(comment(loop_rounds), url: nil)
    assert_nil read(comment(loop_rounds), url: URL.sub('pull/1', 'pull/2'))
  end

  # Reviews published before this line existed carry no totals, and a report could quote the marker.
  def test_a_comment_without_its_own_totals_ignores_quoted_counts
    marker = comment(loop_rounds)['body'][/<!-- shaka:review-tally .*-->/]
    quoted = comment([round(report: report(body: "#{marker}\n"))])
    quoted['body'].sub!(/^<!-- shaka:review-tally .*-->\n\n/, '')

    quoted['body'].sub!(/^\*\*Commits reviewed:.*$/, '')
    assert_equal "#{LABEL} Incomplete review history. [review comment](#{URL}).", line(read(quoted))
    assert_equal "**Linked code review:** [review comment](#{URL})", line(nil)
  end

  def test_malformed_totals_are_ignored
    body = comment(loop_rounds)['body']
    ['"commits":"2"', '"commits":-2', '"commits":2,"findings":{"<b>":1}', '"commits":'].each do |change|
      tampered = body.sub('"commits":2', change)
      tampered = tampered.sub(/,"findings":\{"fixed[^}]*\}/, '') if change.include?('<b>')

      refute_equal body, tampered
      assert_nil Shaka::LocalReviewTally.read(tampered)
    end
  end

  def test_a_failed_lookup_leaves_the_link
    assert_nil read(nil)
  end

  def test_no_linked_review_adds_nothing
    assert_empty Shaka::RiskReview.render({}, nil)
    assert_nil line(nil, 'review' => 'https://example.com/x')
  end
end

# The totals are optional: a comment is built and fitted without them, and gains them only where it has room, so
# they never displace review evidence or keep a review from publishing or from being archived.
class PublicationReviewTotalsSizeTest < Minitest::Test
  include PublishedReviewFixture

  LIMIT = Shaka::LocalReviewLoopComment::LIMIT
  TALLY = /<!-- shaka:review-tally .*-->\n\n/
  GITHUB = Struct.new(:repository, :number).new('o/r', 7)

  # The size GitHub's limit applies to once a later review replaces this comment.
  def archived(body) = Shaka::LocalReviewHistory.new(GITHUB).archive_size(body)

  def published(padding, before: [])
    publish([*before, round(report: report(body: 'x' * padding))], earlier: [prior])
  end

  # Report padding that fills the archived comment to the limit without its totals.
  def full(**) = 1 + LIMIT - archived(published(1, **).first.sub(TALLY, ''))

  def test_totals_join_a_comment_only_while_it_still_fits_archived
    most = full - published(1).first[TALLY].length
    (last_with, *), (first_without, *) = published(most), published(most + 1)

    assert_equal LIMIT, archived(last_with)
    assert_match TALLY, last_with
    refute_match TALLY, first_without
  end

  def test_a_comment_without_room_keeps_everything_else
    body, = published(full)

    assert_equal LIMIT, archived(body)
    assert_nil Shaka::LocalReviewTally.read(body)
    ['pull/7#issuecomment-3', '**Commits reviewed:**', '**Cap outcome:**', 'x' * full].each { assert_includes body, it }
    assert_equal HEAD, Shaka::ReviewAttestation.read(body).head
  end

  # Room for the totals never comes from moving an earlier commit's reports to another comment.
  def test_reports_stay_in_place_when_there_is_no_room
    before = [round(EARLIER)]
    comments = published(full(before:), before:)

    assert_equal 1, comments.size
    refute_match TALLY, comments.first
  end
end
