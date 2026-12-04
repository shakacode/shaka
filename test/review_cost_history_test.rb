# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../skills/shaka/lib/shaka/usage/review_cost_history'
require_relative '../skills/shaka/lib/shaka/publication/throughput_stats'

module ReviewCostFixtures
  REPO = 'shakacode/shaka'
  Github = Struct.new(:repository, :issue_comments) do
    def api(path)
      login = path.split('/')[-2]
      { 'permission' => login == 'writer' ? 'write' : 'read', 'user' => { 'login' => login } }
    end
  end

  # Public execution tables and usage columns from these PRs. Only the native source
  # and response identifiers and time intervals are replaced with fixture-local values.
  def historical(number)
    File.read(File.join(__dir__, "fixtures/review_cost_history/pr-#{number}.txt"))
  end

  def client(text)
    comments = text.scan(%r{<!-- shaka:reply:.*?</details>}m).map { |body| comment(body, 'writer') }
    Github.new(REPO, comments)
  end

  def comment(body, login) = { 'user' => { 'login' => login }, 'body' => body }
  def managed(body) = [Shaka::Publishing::OPEN_MARK, body, Shaka::Publishing::CLOSE_MARK].join("\n")

  def input(native)
    block, identity = native.last
    record = identity.merge('columns' => JSON.parse(block[Shaka::UsageDetails::HIDDEN, 1]))
    { 'usage' => { 'records' => [record], 'note' => '' } }
  end

  def same_repo_pull(number, data)
    repo = { 'repo' => { 'full_name' => REPO } }
    { 'number' => number, 'head' => repo, 'base' => repo, 'body' => managed(data) }
  end

  def replays(number)
    data = historical(number)
    github = client(data)
    yield github if block_given?
    native = Shaka::UsageRecords.parsed_blocks(data)
    pull = same_repo_pull(number, native.map(&:first).join("\n\n"))
    [publish(input(native), pull, github), publish(input(native), pull, nil)]
  end

  def publish(content, pull, github)
    merged, = Shaka::ReviewCostHistory.carry(content, pull, recover_from: github)
    detail = Shaka::UsageDetails.new(merged.fetch('usage')).detail
    pull['body'] = managed("<details>\n<summary>Usage and cost</summary>\n\n#{detail.fetch('body')}\n\n</details>")
    detail
  end
end

class ReviewCostHistoryTest < Minitest::Test
  include ReviewCostFixtures

  def test_1276_includes_an_earlier_ledger_but_does_not_recount_eight_native_reviews
    first, second = replays(1276)
    assert_equal '$7.13', first.fetch('estimate')
    assert_includes first.fetch('body'), '$5.48 estimated'
    assert_includes first.fetch('body'), '30 rounds'
    assert_equal first, second
  end

  def test_1253_keeps_both_unpriced_codex_reviews
    first, second = replays(1253)
    assert_equal '$4.32+', first.fetch('estimate')
    assert_includes first.fetch('body'), '$0.31+ estimated'
    assert_includes first.fetch('body'), '4 rounds. 2 have unknown'
    assert_equal first, second
  end

  def test_recovery_is_explicit_and_a_saved_snapshot_never_queries_github
    data = historical(1276)
    usage = input(Shaka::UsageRecords.parsed_blocks(data))
    pull = same_repo_pull(1276, data)
    plain = publish(usage, pull, nil)
    assert_equal '$3.03', plain.fetch('estimate')
    recovered = publish(usage, pull, client(data))
    assert_equal recovered, publish(usage, pull, Object.new)
    assert_raises(Shaka::Error) { publish(usage, pull.merge('number' => 1253), nil) }
  end

  def test_an_unreadable_table_is_visible_without_inventing_a_round
    detail = replays(1253) do |github|
      github.issue_comments.first['body'].sub!('Execution metadata', 'Unavailable')
    end.first
    assert_includes detail.fetch('body'), 'Unreadable ledgers: 1'
    assert_includes detail.fetch('body'), '0 rounds'
    assert_equal '$4.32+', detail.fetch('estimate')
  end

  def test_a_fork_cannot_supply_carry_or_trigger_a_comment_read
    data = historical(1253)
    content = input(Shaka::UsageRecords.parsed_blocks(data))
    pull = { 'base' => { 'repo' => { 'full_name' => REPO } }, 'head' => { 'repo' => { 'full_name' => 'fork/shaka' } } }
    fresh, stats = Shaka::ReviewCostHistory.carry(content, pull)
    assert_equal content, fresh
    assert_equal 'fork', stats.fetch('skipped')
  end

  def test_public_replies_and_continuations_cannot_add_rounds
    original = replays(1276)
    altered = replays(1276) do |github|
      body = github.issue_comments.first.fetch('body').gsub('$0.24', '$9.99')
      github.issue_comments << comment(body, 'outside')
      github.issue_comments << comment(body.sub(' -->', '-1 -->'), 'writer')
    end
    assert_equal original, altered
  end
end

class ReviewCostPreviewTest < Minitest::Test
  include ReviewCostFixtures

  def test_supported_previews_keep_the_candidate_rendering_and_the_recovered_costs
    rendered = Shaka::ReviewCostSnapshot.preview(recovered_content, 'preview-root') do |plain|
      assert plain.fetch('usage').key?(:review_history)
      detail = Shaka::UsageDetails.new(plain.fetch('usage')).detail
      ['Candidate usage table', Shaka::UsageEstimate.markdown(detail), Shaka::UsageDetailsBlock.from_detail(detail)].join("\n")
    end
    assert_includes rendered, 'Candidate usage table'
    assert_includes rendered, '**Estimated token costs:** $7.13'
    assert_includes rendered, '$5.48 estimated'
  end

  def test_an_old_preview_cannot_claim_coverage_after_dropping_the_snapshot
    error = assert_raises(Shaka::Error) { Shaka::ReviewCostSnapshot.preview(recovered_content, '.') { 'older output' } }
    assert_includes error.message, 'No description was published'
  end

  def recovered_content
    text = historical(1276)
    native = Shaka::UsageRecords.parsed_blocks(text)
    pull = same_repo_pull(1276, native.map(&:first).join("\n"))
    Shaka::ReviewCostHistory.carry(input(native), pull, recover_from: client(text)).first
  end
end
