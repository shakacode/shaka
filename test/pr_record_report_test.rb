# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/pr_record_report'

# https://github.com/shakacode/shaka/issues/1491: nothing gathered merged pull requests' Not verified lines,
# so a claim such as an untried first release was rediscovered by rereading descriptions one at a time.
class PrRecordReportTest < Minitest::Test
  CLAIM = 'No real release was published; 1.0.0 will be the first.'

  def test_a_published_claim_is_read_back_from_the_rendered_description
    record = only_record(published(not_verified: CLAIM))

    assert_equal CLAIM, record['not_verified']
  end

  # Since #810 a pull request that proved everything publishes no line at all.
  def test_a_pull_request_that_proved_every_claim_carries_no_claim
    body = published(not_verified: 'Nothing.')

    refute_includes body, '**Not verified:**'
    assert_equal(['proved', nil], only_record(body).values_at('status', 'not_verified'))
  end

  # Between #553 and #810 the line was always published, even to say nothing went unproven.
  def test_the_earlier_layout_that_published_nothing_carries_no_claim
    body = "<!-- shaka:begin -->\n## Intent\n\n**Why:** A reason.\n\n## Verification\n\n- Ran `bin/validate`.\n\n" \
           "**Not verified:** Nothing.\n<!-- shaka:end -->"

    assert_equal 'proved', only_record(body)['status']
  end

  # From late October to early November the line sat inside the Evidence and limitations fold.
  def test_the_folded_layout_still_yields_its_claim
    body = "<!-- shaka:begin -->\n## Intent\n\n**Why:** A reason.\n\n## Verification\n\n<details>\n" \
           "<summary>Evidence and limitations</summary>\n\n- Ran `bin/validate`.\n\n**Not verified:** #{CLAIM}\n\n" \
           "</details>\n<!-- shaka:end -->"

    assert_equal CLAIM, only_record(body)['not_verified']
  end

  # The summary comes before Intent; an example in it must not stand in for the real claim.
  def test_an_example_in_the_summary_is_not_the_claim
    example = "Example:\n\n```markdown\n## Intent\n\n## Verification\n\n**Not verified:** Example only.\n```\n\n"
    body = published(not_verified: CLAIM).sub("<!-- shaka:begin -->\n", "<!-- shaka:begin -->\n#{example}")

    assert_equal CLAIM, only_record(body)['not_verified']
    assert_equal CLAIM, only_record(body.sub("```markdown\n## Intent\n\n", "```markdown\n"))['not_verified']
  end

  # A shorter fence line inside a longer fence is content, not the end of the block.
  def test_a_shorter_fence_inside_a_longer_one_does_not_close_it
    example = "````markdown\nAn unclosed fence:\n```ruby\n## Intent\n\n## Verification\n\n" \
              "**Not verified:** Example only.\n````\n\n"
    body = published(not_verified: CLAIM).sub("<!-- shaka:begin -->\n", "<!-- shaka:begin -->\n#{example}")

    assert_equal %w[claim] + [CLAIM], only_record(body).values_at('status', 'not_verified')
  end

  def test_a_description_without_a_verification_section_is_unknown
    before_sections = "<!-- shaka:begin -->\n## Checkpoint\n\nReady.\n<!-- shaka:end -->"
    by_hand = "## Verification\n\n**Not verified:** Written by a person, outside the helper's region."

    assert_equal 'UNKNOWN', only_record(before_sections)['status']
    assert_equal 'UNKNOWN', only_record(by_hand)['status']
  end

  # Shaka writes UNKNOWN for a value it lacks, so a published claim may read UNKNOWN; it is still a claim.
  def test_a_claim_that_reads_unknown_stays_a_claim
    assert_equal(%w[claim UNKNOWN], only_record(published(not_verified: 'UNKNOWN')).values_at('status', 'not_verified'))
  end

  # A line in another section, such as a folded note, is not the pull request's unproven claim.
  def test_only_the_verification_section_is_read
    body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->',
                                                   "## Detail\n\n**Not verified:** Not a claim.\n<!-- shaka:end -->")

    assert_equal 'proved', only_record(body)['status']
  end

  # A details item the author supplied folds inside the evidence; its text is not the helper's line.
  def test_an_authors_details_item_is_not_the_claim
    item = "<details>\n<summary>Example</summary>\n\n**Not verified:** Example only.\n\n</details>"
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n#{item}\n\n</details>\n"
    body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->', "#{fold}<!-- shaka:end -->")

    assert_equal 'proved', only_record(body)['status']
  end

  def test_markdown_lists_claims_and_names_what_it_could_not_read
    pulls = [pull(3, published(not_verified: CLAIM), '2026-11-29T10:00:00Z'),
             pull(1, published(not_verified: 'Nothing.')), pull(2, 'Written without Shaka.'),
             pull(4, published(not_verified: 'Edited by a fork.')).merge('isCrossRepository' => true)]

    output = run_report(pulls)

    assert_includes output, 'Of 4 merged pull requests, 1 left a claim unproven, 1 proved every claim, ' \
                            '1 had no Verification section Shaka published (UNKNOWN), and 1 came from forks'
    assert_includes output, "- [#3](https://github.com/shakacode/shaka/pull/3), merged 2026-11-29: #{CLAIM}"
    assert_includes output, 'UNKNOWN: [#2](https://github.com/shakacode/shaka/pull/2)'
    refute_includes output, 'Edited by a fork.'
  end

  def test_json_keeps_one_record_per_pull_request_in_merge_order
    pulls = [pull(2, published(not_verified: CLAIM), '2026-11-29T10:00:00Z'),
             pull(1, published(not_verified: 'Nothing.'))]

    report = JSON.parse(run_report(pulls, '--format', 'json', '--limit', '2'))

    assert_equal([1, 2], report['records'].map { |record| record['number'] })
    assert report['truncated']
  end

  # GitHub's search returns at most 1,000 pull requests even when --limit asks for more.
  def test_a_search_at_githubs_cap_says_to_narrow_the_dates
    pulls = Array.new(1000) { |index| pull(index + 1, 'Written without Shaka.') }

    output = run_report(pulls, '--limit', '1500')

    assert_includes output, "GitHub's search stopped at 1000 pull requests; narrow the dates."
  end

  def test_refuses_a_missing_start_with_its_own_usage
    _output, error = capture_io { assert_equal 1, Shaka::PrRecordReport.run(%w[report --repository shakacode/shaka]) }

    assert_includes error, 'Usage: shaka pr-record report'
  end

  private

  def only_record(body)
    JSON.parse(run_report([pull(1, body)], '--format', 'json'))['records'].first
  end

  # The Intent and Verification sections the helper publishes, inside its region of the description.
  def published(not_verified:)
    content = { 'intent' => INTENT, 'verification' => VERIFICATION.merge('not_verified' => not_verified) }
    "<!-- shaka:begin -->\n#{Shaka::IntentVerification.render(content).join("\n\n")}\n<!-- shaka:end -->"
  end

  def pull(number, body, merged = '2026-11-03T12:00:00Z')
    { 'number' => number, 'url' => "https://github.com/shakacode/shaka/pull/#{number}", 'mergedAt' => merged,
      'createdAt' => '2026-11-03T11:00:00Z', 'isCrossRepository' => false, 'body' => body }
  end

  def run_report(pulls, *extra)
    output, = capture_io do
      arguments = ['report', '--repository', 'shakacode/shaka', '--since', '2026-11-01', *extra]
      assert_equal 0, Shaka::PrRecordReport.run(arguments, fetch: ->(_options) { pulls })
    end
    output
  end
end
