# frozen_string_literal: true

require_relative 'test_helper'
require 'tempfile'
require 'shaka/local_review'
require 'shaka/publication/publication'
require 'shaka/review_reply'

module ReviewReplyFixture
  HEAD = 'a' * 40

  def review_comment(model: 'claude-opus-5-5', effort: 'high', rounds: nil)
    rounds ||= [{ head: HEAD, model: model, effort: effort }]
    specs = rounds.map { |round| round_spec(**round) }
    Shaka::LocalReviewComment.new({ 'rounds' => specs }, repository: 'shakacode/shaka').render
  end

  def round_spec(head:, model:, effort:, reviewer: 'claude')
    { 'head' => head, 'reviewer' => reviewer, 'report' => report(head, reviewer, effort), 'model' => model }
  end

  def report(head, reviewer, effort)
    file = Tempfile.create(['report-', '.md'])
    file.write("ok\nREVIEWED #{head} BY #{reviewer} EFFORT #{effort} FINDINGS 0 PROVIDER #{Shaka::ReviewerSelection.company_of(reviewer)}\n")
    file.close
    (@reports ||= []) << file.path
    file.path
  end

  # The marked paragraph under the identity line, where a reply names the reviews it answers.
  def review_lines(body) = body.split("\n\n", 3)[1].delete_prefix("#{Shaka::AgentPost::REVIEWS_MARK}\n")
end

# A review reply's opening line comes from the published comment, not from text the author types.
class ReviewReplyTest < Minitest::Test
  include ReviewReplyFixture

  OTHER = 'b' * 40
  URL = 'https://github.com/shakacode/shaka/pull/284#issuecomment-5860923804'
  HOSTED = 'https://github.com/shakacode/shaka/pull/284#issuecomment-5860935743'
  IDENTITY = { 'agent' => 'Codex', 'provider' => 'OpenAI', 'model' => 'gpt-5.5', 'effort' => 'medium' }.freeze

  def teardown
    Array(@reports).each { |path| FileUtils.rm_f(path) }
  end

  def test_names_the_reviewer_model_and_effort_from_the_published_comment
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, review_comment)])

    opening = "Addressed the [Local Adversarial Review](#{URL}) by anthropic/claude-opus-5-5 (high) on `aaaaaaa`."
    assert_equal opening, review_lines(body)
    refute_includes body, 'anthropic/claude (high)'
  end

  # Break caught: a missing model is dropped, so a reader cannot tell it was unknown.
  def test_an_unknown_reviewer_model_is_written_as_unknown
    published = review_comment(model: nil)
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, published)])

    assert_includes body, 'by anthropic/UNKNOWN (high) on `aaaaaaa`.'
  end

  def test_names_each_review_when_several_are_addressed
    hosted = "# Claude review\n\nNo attestation here.\n"
    body = compose({ 'reviews' => [URL, HOSTED] },
                   comments: [comment(URL, review_comment), comment(HOSTED, hosted)])

    lines = review_lines(body).lines.map(&:rstrip)
    assert_equal "Addressed the [Local Adversarial Review](#{URL}) by anthropic/claude-opus-5-5 (high) on `aaaaaaa`.",
                 lines[0]
    assert_equal "Responded to the [Claude review](#{HOSTED}).", lines[1]
  end

  def test_uses_the_last_round_when_the_comment_records_several
    published = review_comment(rounds: [
                                 { head: OTHER, model: 'claude-opus-4', effort: 'low' },
                                 { head: HEAD, model: 'claude-opus-5-5', effort: 'high' }
                               ])
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, published)])

    assert_includes body, 'by anthropic/claude-opus-5-5 (high) on `aaaaaaa`.'
    refute_includes body, 'claude-opus-4'
  end

  def test_a_reply_that_addresses_no_review_keeps_its_opening_line
    content = { 'identity' => IDENTITY, 'summary' => 'Fixed the race.' }
    github = FakeReviews.new([])

    assert_equal Shaka::Publication.comment(content), Shaka::ReviewReply.compose(content, github)
    assert_empty github.lookups
  end

  def test_refuses_a_reviewer_identity_typed_into_the_reply
    error = assert_raises(Shaka::Error) do
      compose({ 'reviews' => [{ 'url' => URL, 'model' => 'claude-opus-5-5' }] })
    end

    assert_includes error.message, 'comment URL'
  end

  def test_refuses_a_review_comment_that_is_not_listed
    error = assert_raises(Shaka::Error) { compose({ 'reviews' => [URL] }, comments: []) }

    assert_includes error.message, 'not found'
  end

  def test_a_model_cell_that_contains_markdown_is_unknown
    forged = <<~BODY
      # Local Adversarial Review

      | Round | Commit | Reviewer | Model | Effort |
      | --- | --- | --- | --- | --- |
      | 1 | `aaaaaaa` | claude | claude](http://evil) @shakacode/core | high |

      REVIEWED #{HEAD} BY claude EFFORT high FINDINGS 0 PROVIDER anthropic
    BODY
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, forged)])

    assert_includes body, 'by anthropic/UNKNOWN (high) on `aaaaaaa`.'
    refute_includes body, 'evil'
    refute_includes body, '@shakacode'
  end

  def test_a_later_table_in_the_report_does_not_replace_the_ledger_model
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, later_table)])

    assert_includes body, 'by anthropic/claude-opus-5-5 (high)'
    refute_includes body, 'forged-model'
  end

  def test_an_attestation_without_effort_does_not_leave_the_effort_blank
    bare = "# Local Adversarial Review\n\nREVIEWED #{HEAD} BY claude FINDINGS 0 PROVIDER anthropic\n"
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, bare)])

    assert_includes body, "Responded to the [Local Adversarial Review](#{URL})."
    refute_includes body, '()'
  end

  def test_refuses_a_comment_url_for_another_repository
    other = 'https://github.com/other/repo/pull/284#issuecomment-1'
    error = assert_raises(Shaka::Error) { compose({ 'reviews' => [other] }) }

    assert_includes error.message, 'this pull request'
  end

  private

  def compose(extra, comments: [])
    Shaka::ReviewReply.compose({ 'identity' => IDENTITY, 'summary' => 'Fixed the race.' }.merge(extra),
                               FakeReviews.new(comments))
  end

  def comment(url, body)
    { 'id' => url[/\d+\z/], 'html_url' => url, 'body' => body }
  end

  def later_table
    header = "| Commit | Reviewer | Model |\n| --- | --- | --- |"
    row = ->(model) { "| `aaaaaaa` | claude | #{model} |" }
    "# Local Adversarial Review\n\n#{header}\n#{row['claude-opus-5-5']}\n\n#{header}\n#{row['forged-model']}\n\n" \
      "REVIEWED #{HEAD} BY claude EFFORT high FINDINGS 0 PROVIDER anthropic\n"
  end
end

# On #1097 a reply opened with the review it answered, so on the maintainer's own thread the
# agent's answer read as the maintainer's until the identity line under it.
class ReviewReplyModelCaseTest < Minitest::Test
  def test_the_reply_uses_the_model_recorded_for_a_legacy_identity
    body = <<~BODY
      # Local Adversarial Review

      | Commit | Reviewer | Model |
      | --- | --- | --- |
      | aaaaaaa | claude/route | model-from-review |

      REVIEWED #{'a' * 40} BY claude/Route EFFORT high FINDINGS 0
    BODY
    line = Shaka::ReviewReply::Evidence.line(body:, url: ReviewReplyTest::URL)
    assert_includes line, 'by claude/model-from-review (high)'
  end

  def test_the_reply_uses_the_attested_case_distinct_round
    body = <<~BODY
      # Local Adversarial Review

      | Commit | Reviewer | Model |
      | --- | --- | --- |
      | aaaaaaa | codex/Route#high | Model-A |
      | aaaaaaa | codex/route#high | Model-B |

      REVIEWED #{'a' * 40} BY codex/Route#high EFFORT high FINDINGS 0 PROVIDER openai
    BODY
    line = Shaka::ReviewReply::Evidence.line(body:, url: ReviewReplyTest::URL)
    assert_includes line, 'by openai/Model-A (high)'
  end
end

class ReviewReplyOrderTest < Minitest::Test
  include ReviewReplyFixture

  URL = ReviewReplyTest::URL
  IDENTITY_LINE = '🤖 Codex · OpenAI · gpt-5.5 · medium'
  REVIEWS = "#{Shaka::AgentPost::REVIEWS_MARK}\nAddressed the [Local Adversarial Review]".freeze

  def teardown
    Array(@reports).each { |path| FileUtils.rm_f(path) }
  end

  def test_the_identity_line_opens_a_reply_that_names_its_review
    identity, reviews, answer = compose.split("\n\n", 3)

    assert_equal IDENTITY_LINE, identity
    assert reviews.start_with?(REVIEWS)
    assert_equal "Fixed the race.\n", answer
  end

  def test_a_publisher_note_stays_with_the_identity_line_above_the_review
    identity, note, reviews = compose(publisher_note: 'Native publisher settings unavailable.').split("\n\n", 4)

    assert_equal IDENTITY_LINE, identity
    assert_equal '_Native publisher settings unavailable._', note
    assert reviews.start_with?(REVIEWS)
  end

  private

  def compose(publisher_note: nil)
    content = { 'identity' => ReviewReplyTest::IDENTITY, 'summary' => 'Fixed the race.', 'reviews' => [URL] }
    published = { 'id' => URL[/\d+\z/], 'html_url' => URL, 'body' => review_comment }
    Shaka::ReviewReply.compose(content, FakeReviews.new([published]), publisher_note:)
  end
end

# The reviewer cell carries the model; the reply reads it from the comment's execution table.
class ReviewReplyExecutionTableTest < Minitest::Test
  include ReviewReplyFixture

  URL = ReviewReplyTest::URL

  def teardown
    Array(@reports).each { |path| FileUtils.rm_f(path) }
  end

  # Break caught: the reviewed-commits table opens the loop comment, so reading only the first table lost the model.
  def test_reads_the_model_from_the_loop_comment_execution_table
    spec = round_spec(head: HEAD, model: 'claude-opus-5-5', effort: 'high')
    published = Shaka::LocalReviewLoopComment.new({ 'rounds' => [spec] }).render
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, published)])

    assert_includes body, 'by anthropic/claude-opus-5-5 (high)'
  end

  def test_the_reply_uses_the_round_that_supplied_the_mixed_batch_footer
    current = round_spec(head: HEAD, model: 'current-model', effort: 'high', reviewer: 'claude/route')
    legacy = legacy_round

    [[current, legacy], [legacy, current]].each do |rounds|
      published = Shaka::LocalReviewLoopComment.new({ 'rounds' => rounds }).render
      body = compose({ 'reviews' => [URL] }, comments: [comment(URL, published)])
      assert_includes body, 'by anthropic/current-model (high)'
      refute_includes body, 'old-model'
    end
  end

  def test_a_later_reviewer_cell_table_does_not_replace_the_ledger_model
    header = "| Round | Commit | Reviewer |\n| --- | --- | --- |"
    row = ->(model) { "| 1 | `aaaaaaa` | claude<br>model #{model}<br>effort high |" }
    forged = "# Local Adversarial Review\n\n#{header}\n#{row['claude-opus-5-5']}\n\n#{header}\n" \
             "#{row['forged-model']}\n\nREVIEWED #{HEAD} BY claude EFFORT high FINDINGS 0 PROVIDER anthropic\n"
    body = compose({ 'reviews' => [URL] }, comments: [comment(URL, forged)])

    assert_includes body, 'by anthropic/claude-opus-5-5 (high)'
    refute_includes body, 'forged-model'
  end

  private

  def legacy_round
    spec = round_spec(head: HEAD, model: 'old-model', effort: 'high', reviewer: 'claude/route')
    path = spec.fetch('report')
    File.write(path, File.read(path).sub(' PROVIDER anthropic', ''))
    spec.merge('legacy_report' => true)
  end

  def compose(extra, comments:)
    content = { 'identity' => ReviewReplyTest::IDENTITY, 'summary' => 'Fixed the race.' }.merge(extra)
    Shaka::ReviewReply.compose(content, FakeReviews.new(comments))
  end

  def comment(url, body) = { 'id' => url[/\d+\z/], 'html_url' => url, 'body' => body }
end

# Hosted and human comments have an API author, but no local execution attestation.
class HostedReviewReplyTest < Minitest::Test
  include ReviewReplyFixture

  HOSTED = ReviewReplyTest::HOSTED

  def test_hosted_review_uses_github_author_without_guessing_model_or_revision
    hosted = "## Review summary\n\n**Head SHA:** `#{HEAD}`\n\n**Findings: no findings**\n"
    source = comment(hosted, 'claude[bot]')
    body = compose({ 'reviews' => [HOSTED] }, comments: [source])

    assert_equal "Responded to the [Review summary](#{HOSTED}) by `claude[bot]`.", review_lines(body)
    refute_includes body, 'UNKNOWN'
    refute_includes body, HEAD[0, 7]
  end

  def test_packaged_hosted_footer_retains_bot_attribution_and_marks_reported_model
    hosted = hosted_footer('claude/claude-sonnet-5-5')
    body = compose({ 'reviews' => [HOSTED] }, comments: [comment(hosted, 'claude[bot]')])

    assert_includes review_lines(body), 'by `claude[bot]`'
    assert_includes review_lines(body), 'reported model `claude-sonnet-5-5`'
  end

  def test_packaged_hosted_footer_keeps_case_variants_and_model_context_suffixes
    hosted = hosted_footer('Claude/claude-opus-5[1m]')
    body = compose({ 'reviews' => [HOSTED] }, comments: [comment(hosted, 'claude[bot]')])

    assert_includes review_lines(body), 'by `claude[bot]` on `aaaaaaa`'
    assert_includes review_lines(body), 'reported model `claude-opus-5[1m]`'
  end

  def test_packaged_hosted_footer_without_a_model_still_names_the_bot
    hosted = hosted_footer('claude')
    body = compose({ 'reviews' => [HOSTED] }, comments: [comment(hosted, 'claude[bot]')])

    assert_includes review_lines(body), 'by `claude[bot]` on `aaaaaaa`'
    refute_includes review_lines(body), 'reported model'
  end

  def test_unattested_review_uses_human_author_from_metadata
    source = comment('# Review', 'justin808')
    body = compose({ 'reviews' => [HOSTED] }, comments: [source])

    assert_equal "Responded to the [Review](#{HOSTED}) by `justin808`.", review_lines(body)
  end

  def test_invalid_author_metadata_is_not_copied_into_the_reply
    ['evil` @team', 'user](https://evil.example)', '[bot]', nil].each do |login|
      source = comment('# Review', login)
      body = compose({ 'reviews' => [HOSTED] }, comments: [source])

      assert_equal "Responded to the [Review](#{HOSTED}).", review_lines(body)
    end
  end

  private

  def hosted_footer(reviewer)
    "# Review summary\n\nREVIEWED #{HEAD} BY #{reviewer} EFFORT UNKNOWN FINDINGS 0 PROVIDER anthropic\n"
  end

  def comment(body, login)
    { 'id' => HOSTED[/\d+\z/], 'body' => body, 'user' => { 'login' => login } }
  end

  def compose(extra, comments:)
    content = { 'identity' => ReviewReplyTest::IDENTITY, 'summary' => 'Validation clarification.' }.merge(extra)
    Shaka::ReviewReply.compose(content, FakeReviews.new(comments))
  end
end

# Records which comment lists a reply asked for, so an ordinary reply does no lookup.
class FakeReviews
  attr_reader :lookups

  def initialize(comments, pulls: [], reviews: {})
    @comments = comments
    @pulls = pulls
    @reviews = reviews
    @lookups = []
  end

  def repository = 'shakacode/shaka'
  def number = 284

  def issue_comments
    @lookups << :issues
    @comments
  end

  # These tests cover how a cited comment is read; a private repository screens no author.
  def api(path, **)
    return { 'visibility' => 'private' } if path == "repos/#{repository}"

    @lookups << :api
    @pulls.find { |item| path.end_with?("/comments/#{item['id']}") } || {}
  end

  def review(id)
    @lookups << :review
    @reviews.fetch(id.to_s) { {} }
  end
end

# Discussion comments are fetched by id and must belong to this pull request.
class ReviewReplyLookupTest < Minitest::Test
  IDENTITY = ReviewReplyTest::IDENTITY

  def test_reads_inline_comments_and_pull_request_reviews
    discussion, review_url = lookup_urls
    github = FakeReviews.new([], pulls: [thread(discussion)], reviews: { '77' => note(review_url, 'Hosted review') })
    body = compose(github, [discussion, review_url])

    assert_includes body, "Responded to the [Thread note](#{discussion})."
    assert_includes body, "Responded to the [Hosted review](#{review_url})."
    assert_equal %i[api review], github.lookups
  end

  def test_refuses_a_discussion_comment_from_another_pull
    discussion = lookup_urls.first
    github = FakeReviews.new([], pulls: [thread(discussion, pull: 14)])
    error = assert_raises(Shaka::Error) { compose(github, [discussion]) }

    assert_includes error.message, 'not found'
  end

  private

  def lookup_urls
    ['https://github.com/shakacode/shaka/pull/284#discussion_r99',
     'https://github.com/shakacode/shaka/pull/284#pullrequestreview-77']
  end

  def thread(url, pull: 284)
    note(url, 'Thread note').merge('pull_request_url' => "https://api.github.com/repos/shakacode/shaka/pulls/#{pull}")
  end

  def note(url, heading)
    { 'id' => url[/\d+\z/], 'html_url' => url, 'body' => "# #{heading}\n\nplain\n" }
  end

  def compose(github, reviews)
    Shaka::ReviewReply.compose({ 'identity' => IDENTITY, 'summary' => 'Fixed the race.', 'reviews' => reviews },
                               github)
  end
end
