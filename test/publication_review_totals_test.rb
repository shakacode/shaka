# frozen_string_literal: true

require_relative 'local_review_commit_publish_test'
require_relative 'publication_risk_review_test'
require 'shaka/local_review/published_review'

# A reader deciding how carefully to review could not see how much review a PR had already had, or what became of
# the findings, without opening the review comment.
class PublicationReviewTotalsTest < Minitest::Test
  include LocalReviewCommentFixture

  URL = 'https://github.com/owner/repo/pull/1#issuecomment-5'
  EARLIER_URL = 'https://github.com/owner/repo/pull/1#issuecomment-4'
  DEFECT = NIT.merge('id' => 'D1', 'class' => 'defect', 'summary' => 'Lost writes').freeze
  FIXED = DEFECT.merge('disposition' => 'fixed', 'commit' => HEAD).freeze

  FakeGitHub = Struct.new(:issue_comments) { def viewer_login = 'agent' }

  # Two reviewers report one defect, which is fixed; the fix commit gets a nit.
  def loop_rounds
    [round(EARLIER, findings: [FIXED], cost: '$0.50'),
     round(EARLIER, reviewer: 'anthropic/claude', report: report(EARLIER, reviewer: 'anthropic/claude'),
                    findings: [FIXED], cost: '$0.25'),
     round(cost: '$0.10')]
  end

  def comment(rounds, url: URL, login: 'agent')
    review = Shaka::LocalReviewLoopComment.new({ 'rounds' => rounds })
    { 'id' => url[/\d+\z/].to_i, 'html_url' => url, 'user' => { 'login' => login },
      'body' => "<!-- shaka:reply:#{review.key} -->\n#{review.render}" }
  end

  def read(*comments, url: URL) = Shaka::PublishedReview.read(url, FakeGitHub.new(comments))

  def line(totals, head: HEAD, **changes)
    pull = { 'head' => { 'sha' => head }, 'shaka_review' => totals }
    Shaka::RiskReview.render({ 'review' => URL }.merge(changes), pull).join[/^\*\*Code review:.*$/]
  end

  def test_the_section_shows_what_the_published_review_did_and_links_it
    assert_equal "**Code review:** [2 rounds by 2 reviewers](#{URL}) · 2 findings (1 fixed, 1 documented) · $0.85 cost",
                 line(read(comment(loop_rounds)))
  end

  def test_an_open_finding_stands_out
    rounds = [round(findings: [DEFECT.merge('disposition' => 'open')])]

    assert_equal "**Code review:** [1 round by 1 reviewer](#{URL}) · 1 finding (1 open) · **1 needs attention**",
                 line(read(comment(rounds)))
  end

  def test_a_clean_review_says_so
    rounds = [round(findings: [], report: report(findings: 0))]

    assert_equal "**Code review:** [1 round by 1 reviewer](#{URL}) · no findings", line(read(comment(rounds)))
  end

  def test_an_attention_table_after_the_outcome_keeps_the_totals_readable
    body = comment([round(findings: [DEFECT.merge('disposition' => 'open')])])['body']

    assert_equal 1, Shaka::LocalReviewEvidence.pending_count(body)
    assert_equal 1, Shaka::LocalReviewTally.read(body.gsub("\n", "\r\n"))['pending']
    assert_includes body, " -->\n\n| Finding | Status | Reported by |"
  end

  # A rebase starts a new ledger, so its totals alone would hide the reviews before it.
  def test_earlier_reviews_are_linked_as_not_counted
    earlier = comment([round(EARLIER)], url: EARLIER_URL)

    assert line(read(earlier, comment(loop_rounds))).end_with?("· not counting [an earlier review](#{EARLIER_URL})")
    assert_empty read(comment(loop_rounds), comment([round(EARLIER)], url: EARLIER_URL, login: 'other'))['earlier']
  end

  def test_a_review_of_an_earlier_commit_names_it
    assert line(read(comment(loop_rounds)), head: 'd' * 40).end_with?('· last reviewed commit `aaaaaaa`')
  end

  def test_a_small_estimate_is_not_read_as_a_tag
    totals = read(comment(loop_rounds)).merge('cost' => '<$0.01 estimated')

    assert_includes line(totals), '· &lt;$0.01 estimated'
  end

  def test_only_this_accounts_comment_supplies_totals
    assert_nil read(comment(loop_rounds, login: 'other'))
    assert_nil read(comment(loop_rounds), url: nil)
  end

  # Reviews published before this line existed carry no totals, and a report could quote the marker.
  def test_a_comment_without_its_own_totals_shows_only_the_link
    marker = comment(loop_rounds)['body'][/<!-- shaka:review-tally .*-->/]
    quoted = comment([round(report: report(body: "#{marker}\n"))])
    quoted['body'] = quoted['body'].sub(/^<!-- shaka:review-tally .*-->\n\n/, '')

    assert_includes quoted['body'], marker
    assert_nil read(quoted)
    assert_equal "**Code review:** [review comment](#{URL})", line(nil)
  end

  def test_a_partly_reported_cost_keeps_its_minimum_mark
    totals = read(comment(loop_rounds)).merge('cost' => '$0.42+ estimated')

    assert_includes line(totals), '· $0.42+ estimated'
    assert_match Shaka::LocalReviewTally::COST, totals['cost']
  end

  def test_malformed_totals_are_ignored
    body = comment(loop_rounds)['body']
    ['"rounds":"2"', '"rounds":-2', '"rounds":2,"findings":{"<b>":1}', '"rounds":'].each do |change|
      tampered = body.sub('"rounds":2', change)
      tampered = tampered.sub(/,"findings":\{"fixed[^}]*\}/, '') if change.include?('<b>')

      refute_equal body, tampered
      assert_nil Shaka::LocalReviewTally.read(tampered)
    end
  end

  def test_a_failed_lookup_leaves_the_link
    github = FakeGitHub.new
    def github.issue_comments = raise(Shaka::Error, 'GitHub is unavailable.')

    assert_nil Shaka::PublishedReview.read(URL, github)
  end

  def test_no_linked_review_adds_nothing
    assert_empty Shaka::RiskReview.render({}, nil)
    assert_nil line(nil, 'review' => 'https://example.com/x')
  end
end

# The totals are optional, so they never stop a review that otherwise fits from publishing, or from being archived
# once a later review replaces it.
class PublicationReviewTotalsSizeTest < Minitest::Test
  include LocalReviewCommentFixture

  LIMIT = Shaka::LocalReviewLoopComment::LIMIT
  PROGRESS = /^\*\*Commits reviewed:.*\n\n\*\*Cap outcome:.*\n\n/

  # The archive size GitHub's limit applies to once a later review replaces this one.
  def archived(body) = Shaka::LocalReviewHistory.new(GITHUB.new).archive_size(body)
  GITHUB = Struct.new(:repository, :number) { def initialize = super('o/r', 7) }

  def published(padding)
    entry = round(report: report(body: 'x' * padding))
    review = Shaka::LocalReviewLoopComment.new({ 'id' => 'a' * 12, 'rounds' => [entry] })
    review.parts(archive: method(:archived)).first.marked_body
  end

  # Report padding that fills the archived comment to the limit with the totals in it.
  def full = 1 + LIMIT - archived(published(1).sub(PROGRESS, ''))

  def test_a_comment_that_still_fits_archived_keeps_its_totals
    body = published(full)

    assert_equal LIMIT, archived(body)
    refute_nil Shaka::LocalReviewTally.read(body)
  end

  def test_a_comment_past_that_drops_only_its_totals
    body = published(full + 1)

    refute_includes body, 'shaka:review-tally'
    assert_operator archived(body), :<=, LIMIT
    assert_includes body, 'x' * (full + 1)
    assert_equal 0, Shaka::LocalReviewEvidence.pending_count(body)
    assert_equal HEAD, Shaka::ReviewAttestation.read(body).head
  end

  def test_a_comment_that_fits_only_without_its_totals_still_publishes
    fits = full + LIMIT - published(full + 1).length + 1

    assert_equal LIMIT, published(fits).length
    assert_raises(Shaka::Error) { published(fits + 1) }
  end
end
