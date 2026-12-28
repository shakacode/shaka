# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'finish_check_fixture'

class FinishCheckTest < Minitest::Test
  include FinishCheckFixture

  def test_a_current_ready_checkpoint_and_description_region_pass
    result, github = check(comments: [checkpoint])

    assert_equal %w[success finished], result.values_at('state', 'basis')
    path, fields = github.statuses.fetch(0)
    assert_equal "repos/owner/repo/statuses/#{HEAD}", path
    assert_equal({ state: 'success', description: 'Shaka finished aaaaaaa.', context: 'shaka/evidence',
                   target_url: 'https://run' }, fields)
  end

  def test_a_checkpoint_for_an_earlier_head_fails_after_a_push
    result, = check(comments: [checkpoint(head: 'c' * 40)])

    assert_equal 'failure', result['state']
    assert_equal "Stale checkpoint from ccccccc for aaaaaaa. Run /shaka polish #{URL}", result['description']
  end

  def test_a_blocked_or_unfinished_latest_checkpoint_fails
    %w[blocked not_completed].each do |state|
      result, = check(comments: [checkpoint, checkpoint(state, id: 2)])
      assert_equal 'failure', result['state'], state
      assert_includes result['description'], "Checkpoint #{state.tr('_', ' ')}"
    end
  end

  def test_an_untrusted_commenter_cannot_post_the_checkpoint
    result, = check(comments: [checkpoint(author: 'stranger')])

    assert_equal 'failure', result['state']
    assert_includes result['description'], 'No checkpoint'
  end

  def test_a_trusted_user_on_the_default_branch_may_finish_a_teammates_pr
    result, = check(comments: [checkpoint(author: 'maintainer')])

    assert_equal 'success', result['state']
  end

  def test_a_trusted_bot_cannot_post_the_checkpoint
    result, = check(comments: [checkpoint(author: 'claude[bot]')])

    assert_equal 'failure', result['state']
  end

  def test_a_missing_description_region_fails
    result, = check(comments: [checkpoint], body: 'Author text only')

    assert_equal 'failure', result['state']
    assert_equal ['No Shaka description'], result['missing']
    both, = check(comments: [], body: '')
    assert_equal "No checkpoint and no Shaka description for aaaaaaa. Run /shaka polish #{URL}", both['description']
  end

  def test_the_override_line_passes_a_same_repository_pr_and_repeats_its_reason
    result, = check(comments: [], body: "Text\nShaka: skip — hotfix during outage\nMore")

    assert_equal %w[success override], result.values_at('state', 'basis')
    assert_equal 'Skipped: hotfix during outage', result['description']
    hyphen, = check(comments: [], body: 'Shaka: skip - docs typo')
    assert_equal 'Skipped: docs typo', hyphen['description']
  end

  def test_the_override_needs_a_whole_line_and_a_reason
    ['Shaka: skip — ', 'Please do not write Shaka: skip — reason here'].each do |body|
      result, = check(comments: [], body:)
      assert_equal 'failure', result['state'], body
    end
  end

  def test_a_fork_pr_ignores_the_override_and_its_authors_own_checkpoint
    result, = check(comments: [checkpoint], body: "#{REGION}Shaka: skip — trust me", fork: true)

    assert_equal 'failure', result['state']
    assert_match(/\ANo checkpoint for aaaaaaa\. Skip line ignored for this PR\./,
                 result['description'])
    trusted, = check(comments: [checkpoint(author: 'maintainer')], body: REGION, fork: true)
    assert_equal 'success', trusted['state']
  end

  def test_a_read_only_author_on_a_branch_in_this_repository_counts_as_outside_input
    result, = check(comments: [checkpoint(author: 'reader')], author: 'reader', body: "#{REGION}Shaka: skip — mine")

    assert_equal 'failure', result['state']
    assert_match(/\ANo checkpoint for aaaaaaa\. Skip line ignored/, result['description'])
  end

  def test_an_exempt_bot_pr_passes_with_its_reason
    result, = check(comments: [], author: 'dependabot[bot]', body: '')

    assert_equal %w[success exempt], result.values_at('state', 'basis')
    assert_equal 'Exempt: opened by dependabot[bot].', result['description']
    other, = check(comments: [], author: 'cursor[bot]', body: '')
    assert_equal 'failure', other['state']
  end

  def test_a_failed_read_replaces_an_earlier_status_with_an_error
    github = FakeGitHub.new(pull: pull_data, comments: [], fail_comments: true)
    result = Shaka::FinishCheck.new(github).call(publish: true)

    assert_equal 'error', result['state']
    assert_equal 'error', github.statuses.fetch(0).last[:state]
  end

  def test_descriptions_fit_githubs_limit
    pull = Shaka::FinishCheck::Pull.new(url: URL, author: 'dev', head: HEAD, same_repository: true, open: true,
                                        body: "Shaka: skip — #{'x' * 300}")

    assert_equal 140, Shaka::FinishCheck.decide(pull, attested: nil)['description'].length
  end
end

class FinishCheckDescriptionBlockersTest < Minitest::Test
  include FinishCheckFixture

  WARNING = "#{Shaka::MergeWarningRegion::OPEN}\n> **Not ready to merge**\n" \
            "#{Shaka::MergeWarningRegion::CLOSE}\n\n".freeze
  DECISIONS_REGION = "#{Shaka::Publishing::OPEN_MARK}\n#{VERIFICATION}\n#{Shaka::PublicationSections::MARKER}\n" \
                     "## Decisions to make\n- Ship?\n#{Shaka::Publishing::CLOSE_MARK}".freeze

  MARKER = Shaka::PublicationSections::MARKER
  LIST_EXAMPLE = "1. Example\n\n    ```\n    #{MARKER}\n    ```".freeze
  LIST_EXAMPLE_CRLF = LIST_EXAMPLE.gsub("\n", "\r\n").freeze

  def closed_examples
    ["<pre>\n~~~\n</pre>\n\n```\n#{MARKER}\n```", " \t\n```text\nChat name\n```\n\n#{LIST_EXAMPLE}",
     "Paragraph\n2. Example\n   ```\n#{MARKER}\n```",
     "```\n#{MARKER}\n```", LIST_EXAMPLE, LIST_EXAMPLE_CRLF, "1. Example\n \t\n    ~~~md\n    #{MARKER}\n    ~~~~",
     "<details>\n\n#{LIST_EXAMPLE}\n</details>", "- - -\n  ```\n#{MARKER}\n  ```"]
  end

  def test_closed_decision_examples_pass_all_description_checks
    closed_examples.each do |example|
      body = "#{REGION}#{example}"
      assert_nil Shaka::DecisionLabels.guard(nil, {}, body)
      assert_nil Shaka::MergeDescriptionGate.verify!(body)
      result, github = check(comments: [checkpoint], body:)
      assert_equal 'success', result['state'], example
      assert_equal result['state'], github.statuses.fetch(0).last[:state]
    end
  end

  def broken_examples
    ["- Item\n\n  ~~~\n\n~~~\n#{LIST_EXAMPLE}", "\n```text\n```\n```\n#{LIST_EXAMPLE}",
     "<div>\n~~~\n</div>\n\n~~~\n#{LIST_EXAMPLE}", "Prose\n```\ntext\n```\n#{LIST_EXAMPLE}",
     LIST_EXAMPLE.sub("\n\n", "\n"),
     "<details>\n#{LIST_EXAMPLE.sub("\n\n", "\n")}\n</details>", "<pre>\n\n#{LIST_EXAMPLE}\n</pre>",
     "~~~~\n#{LIST_EXAMPLE}", "````\n#{LIST_EXAMPLE}\n```",
     "- - -\n\n    ```\n  #{MARKER}\n    ```",
     "- Parent\n  - Child\n\n    ```\n  #{MARKER}\n  ```",
     "#{LIST_EXAMPLE}\n#{MARKER}", "#{MARKER}\n#{LIST_EXAMPLE}", LIST_EXAMPLE.delete_suffix('    ```'),
     LIST_EXAMPLE.sub("    #{MARKER}", MARKER), LIST_EXAMPLE.sub('    ```', '    ````'),
     LIST_EXAMPLE.sub('    ```', '    ```js```'), LIST_EXAMPLE.sub('1. Example', 'Example')]
  end

  def test_a_real_decision_survives_a_closed_or_broken_list_example
    broken_examples.each do |example|
      body = "#{REGION}\n#{example}"
      assert_raises(Shaka::Error) { Shaka::DecisionLabels.guard(nil, {}, body) }
      assert_raises(Shaka::Error) { Shaka::MergeDescriptionGate.verify!(body) }
      result, github = check(comments: [checkpoint], body:)
      assert_equal ['Open decisions'], result['missing'], example
      assert_equal result['state'], github.statuses.fetch(0).last[:state]
    end
  end

  def test_raw_blocks_that_span_blank_lines_keep_numbered_markers_blocking
    ['<![CDATA[', '<?xml', '<!DOCTYPE', '<!--', '<script>', '<style>', '<textarea>'].each do |opening|
      body = "#{REGION}#{opening}\n#{LIST_EXAMPLE}"
      assert_raises(Shaka::Error) { Shaka::DecisionLabels.guard(nil, {}, body) }
      assert_raises(Shaka::Error) { Shaka::MergeDescriptionGate.verify!(body) }
      assert_equal ['Open decisions'], check(comments: [checkpoint], body:).first['missing'], opening
    end
  end

  def test_a_managed_region_end_does_not_end_raw_html
    body = "#{REGION.sub('Shaka description', '<details>')}#{LIST_EXAMPLE.sub("\n\n", "\n")}\n</details>"
    assert_raises(Shaka::Error) { Shaka::DecisionLabels.guard(nil, {}, body) }
    assert_raises(Shaka::Error) { Shaka::MergeDescriptionGate.verify!(body) }
    assert_equal ['Open decisions'], check(comments: [checkpoint], body:).first['missing']
  end

  def test_warning_delimiters_remain_reserved_even_inside_examples
    ["```\n#{WARNING}\n```", "#{WARNING}\n#{LIST_EXAMPLE}"].each do |example|
      body = "#{REGION}\n#{example}"
      error = assert_raises(Shaka::Error) { Shaka::MergeDescriptionGate.verify!(body) }
      assert_includes error.message, 'merge-warning'
      result, = check(comments: [checkpoint], body:)
      assert_equal ['Merge warning'], result['missing']
      assert_includes result['detail'], 'merge-warning'
    end
  end

  def test_a_merge_warning_banner_fails_even_with_a_passing_or_opted_out_checkpoint
    %w[ready opted_out].each do |state|
      result, = check(comments: [checkpoint(state)], body: "#{WARNING}#{REGION}")

      assert_equal 'failure', result['state'], state
      assert_equal ['Merge warning'], result['missing']
      assert_includes result['description'], 'Merge warning'
    end
  end

  def test_malformed_warning_markers_fail
    broken, = check(comments: [checkpoint], body: "#{Shaka::MergeWarningRegion::OPEN}\n#{REGION}")

    assert_equal ['failure', ['Merge warning']], broken.values_at('state', 'missing')
  end

  def test_open_decisions_fail_inside_outside_or_without_region
    open, = check(comments: [checkpoint], body: DECISIONS_REGION)
    assert_equal ['failure', ['Open decisions']], open.values_at('state', 'missing')

    outside, = check(comments: [checkpoint], body: "#{REGION}\n\n#{Shaka::PublicationSections::MARKER}\n- Ship?")
    assert_equal ['failure', ['Open decisions']], outside.values_at('state', 'missing')

    unwrapped, = check(comments: [checkpoint], body: "#{Shaka::PublicationSections::MARKER}\n- Ship?")
    assert_equal ['failure', ['No Shaka description', 'open decisions']], unwrapped.values_at('state', 'missing')
  end

  def test_combined_warning_and_open_decisions_fail
    both, = check(comments: [checkpoint('opted_out')], body: "#{WARNING}#{DECISIONS_REGION}")

    assert_equal ['failure', ['Merge warning', 'open decisions']], both.values_at('state', 'missing')
    assert_includes both['description'], 'Merge warning and open decisions'
  end

  def test_skip_override_still_passes_with_a_warning_banner
    result, = check(comments: [], body: "#{WARNING}#{REGION}\nShaka: skip — hotfix")

    assert_equal %w[success override], result.values_at('state', 'basis')
  end
end

class ManagedDecisionExamplesTest < Minitest::Test
  include FinishCheckFixture

  def test_the_surrounding_description_controls_whether_a_managed_marker_is_an_example
    example = FinishCheckDescriptionBlockersTest::LIST_EXAMPLE
    body = REGION.sub('Shaka description', example)
    wrapped = "<pre>\n#{body}</pre>"
    marker = Shaka::PublicationSections::MARKER

    refute Shaka::DecisionLabels.asks_for_decisions?(body, managed_only: true)
    assert Shaka::DecisionLabels.asks_for_decisions?(wrapped, managed_only: true)
    assert Shaka::DecisionLabels.asks_for_decisions?(wrapped)
    refute Shaka::DecisionLabels.asks_for_decisions?("#{body}\n#{marker}", managed_only: true)
    assert Shaka::DecisionLabels.asks_for_decisions?("#{body}\n#{marker}")
  end

  def test_a_region_boundary_cannot_complete_a_broken_fence
    example = FinishCheckDescriptionBlockersTest::LIST_EXAMPLE
    broken = REGION.sub("Shaka description\n", example)

    assert Shaka::DecisionLabels.asks_for_decisions?(broken, managed_only: true)
    assert Shaka::DecisionLabels.asks_for_decisions?(broken)
  end
end
