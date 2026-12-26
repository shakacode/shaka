# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/host_round_fixture'

# Checks that do not match the commit or settings the round would claim.
class LocalReviewHostRoundMismatchTest < Minitest::Test
  include HostRoundFixture

  def test_a_provisional_report_is_not_recorded
    with_change do |head|
      File.write(File.join(@root, 'lib.rb'), "puts 'uncommitted'\n")
      assert_includes refused(head, 'claude'), 'clean checkout'

      git(@root, 'checkout', '--', 'lib.rb')
      git(@root, 'switch', '--quiet', '--detach', @base)
      assert_includes refused(head, 'claude'), 'clean checkout'
    end
  end

  # Break caught: a reviewer was started again although its report was already in.
  def test_a_reviewer_that_already_reported_is_refused_before_it_starts_again
    with_change do |head|
      recorded(head, 'codex')
      assert_nil prompt_refusal(head)
      recorded(head, 'claude')

      assert_includes prompt_refusal(head), 'Round 2 already reviewed'
      assert_includes refused(head, 'claude'), 'Round 2 already reviewed'
      assert_equal 0, review(*check_arguments(head, 'claude').take(13)).first, 'plain check recovers a lost result'
    end
  end
end

# Settings that change while a council is half recorded.
class LocalReviewHostRoundSettingsTest < Minitest::Test
  include HostRoundFixture

  # Break caught: the prompt step assumed the earlier settings, so a report was refused after its reviewer ran.
  def test_both_steps_refuse_a_second_reviewer_after_the_settings_change
    with_change do |head|
      recorded(head, 'codex', findings: 1)
      earlier_settings

      assert_includes prompt_refusal(head).to_s, "Record round 1's findings"
      assert_includes refused(head, 'claude'), "Record round 1's findings"
    end
  end

  private

  def earlier_settings
    content = JSON.parse(saved)
    content['rounds'].each { |round| round['settings'] = 'f' * 64 }
    File.write(@ledger, JSON.generate(content))
  end
end

# Mixing launched reviews and host reports in one file could hide an open finding.
class LocalReviewHostRoundMixingTest < Minitest::Test
  include HostRoundFixture

  def test_review_run_cannot_add_to_a_council_file
    with_change do |head|
      recorded(head, 'claude')
      before = saved
      status, result = review('run', '--root', @root, '--base', @base, '--head', head, '--reviewer', 'codex',
                              '--criteria-ref', @base, '--ledger', @ledger)

      assert_equal [1, false, before], [status, result.fetch('attempted'), saved]
      assert_includes result.fetch('reason'), 'did not launch'
    end
  end

  def test_a_council_cannot_add_to_a_review_run_ledger
    with_change do |head|
      launched = Shaka::LocalReviewLedger.new(@ledger)
      launched.start!(base: @base, head:, reviewer: 'openai/codex')
      assert_includes refused(head, 'claude'), 'Wait for codex'

      launched.append!(base: @base, round: { 'head' => head, 'reviewer' => 'openai/codex',
                                             'report' => written_report(head, 'codex', 0) })
      assert_includes refused(head, 'claude'), 'started this ledger'
      assert_includes prompt_refusal(change('second')), 'started this ledger'
      assert_equal 3, JSON.parse(saved).fetch('version')
    end
  end

  # Break caught: the spent budget of a failed launch made two recorded reports unpublishable.
  def test_a_council_cannot_use_a_ledger_whose_only_launch_failed
    with_change do |head|
      launched = Shaka::LocalReviewLedger.new(@ledger)
      launched.start!(base: @base, head:, reviewer: 'openai/codex', budget: { limit: 1, reason: 'One start' })
      launched.finish!

      assert_includes prompt_refusal(head), 'started this ledger'
      assert_includes refused(head, 'claude'), 'started this ledger'
    end
  end

  # Break caught: the refused start saved the task's higher total here, which replaced the council's own limit.
  def test_a_refused_launch_leaves_a_new_file_to_the_council_and_its_limit
    with_change('local_max_rounds' => 1) do |head|
      launch(head, File.join(@outside, 'launched.json'), budget: { limit: 1, reason: 'One start' }).finish!
      assert_raises(Shaka::LocalReviewRoundCap) { launch(head, @ledger) }
      assert_nil saved

      recorded(head, 'claude')
      refute_includes comment, 'Task review budget'
      assert_includes prompt_refusal(change('second')), 'round cap (1) reached'
    end
  end

  def test_a_malformed_task_budget_cannot_hide_the_council_cap
    with_change('local_max_rounds' => 1) do |head|
      recorded(head, 'claude')
      File.write(council_budget_path, 'broken')
      later = change('second')
      assert_includes prompt_refusal(later), 'round cap (1) reached'
      before = saved
      assert_includes refused(later, 'claude'), 'round cap (1) reached'
      assert_equal before, saved
      assert_equal 'broken', File.read(council_budget_path)
    end
  end

  def council_budget_path = File.join(File.dirname(@ledger), 'task-budget.json')

  def launch(head, path, **)
    Shaka::LocalReviewLedger.new(path).tap { |ledger| ledger.start!(base: @base, head:, reviewer: 'openai/codex', **) }
  end

  # Releases that read version 3 would publish these rounds as launched, so they must refuse the file.
  def test_an_older_shaka_cannot_read_a_council_file
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      assert_equal 4, JSON.parse(saved).fetch('version')
      triage(finding('dismissed', note: 'Text is right'))
      assert_equal 4, JSON.parse(saved).fetch('version')
    end
  end
end
