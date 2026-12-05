# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/finish/reread'
require_relative 'finish_command_test'

# What a finish does when a reread before publication differs from the read its evidence came from.
class FinishRereadTest < Minitest::Test
  HEAD = 'a' * 40
  FIX = 'f' * 40
  BEFORE = { 'head' => HEAD, 'base' => 'main', 'base_head' => 'b' * 40, 'merge_base' => 'c' * 40,
             'draft' => false, 'hosted_checks' => { 'states' => [%w[validate pass link]] } }.freeze

  def decide(now = {}, **) = Shaka::Finish::Reread.decide(BEFORE, BEFORE.merge(now), **)['action']

  def test_nothing_changed_continues
    assert_equal 'continue', decide
  end

  def test_only_hosted_check_results_changed_refreshes_the_description_and_checkpoint
    assert_equal 'refresh', decide({ 'hosted_checks' => { 'states' => [%w[validate fail link]] } })
  end

  def test_the_finishs_own_fix_push_refreshes_instead_of_starting_over
    assert_equal 'refresh', decide({ 'head' => FIX }, pushed: FIX)
  end

  def test_any_other_head_starts_over
    assert_equal 'restart', decide({ 'head' => FIX })
    assert_equal 'restart', decide({ 'head' => 'e' * 40 }, pushed: FIX)
  end

  def test_a_retarget_starts_over_even_after_the_finishs_push
    assert_equal 'restart', decide({ 'head' => FIX, 'base' => 'release' }, pushed: FIX)
  end

  def test_a_base_that_moved_restarts_only_when_the_merge_base_moved
    assert_equal 'continue', decide({ 'base_head' => 'd' * 40 })
    assert_equal 'restart', decide({ 'base_head' => 'd' * 40, 'merge_base' => 'd' * 40 })
    assert_equal 'fetch_base', decide({ 'base_head' => 'd' * 40, 'merge_base' => nil })
  end

  def test_a_draft_the_finish_did_not_make_stops
    assert_equal 'stop', decide({ 'draft' => true })
    assert_equal 'continue', decide({ 'draft' => true }, drafted: true)
  end
end

# The finish command compares a reread with a saved plan only when asked.
class FinishRereadCommandTest < Minitest::Test
  include FinishCommandCapture

  def test_a_reread_since_an_earlier_plan_names_what_to_do
    Dir.mktmpdir do |directory|
      before = File.join(directory, 'plan.json')
      output, = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: finish_runner(FinishTest::PULL)) }
      File.write(before, output)

      output, status = capture do
        Shaka::Finish::Command.run(['acme/app', '7', '--reread', '--since', before], runner: finish_runner(FinishTest::PULL))
      end

      assert_equal [0, 'continue'], [status, JSON.parse(output).dig('reread', 'action')]
    end
  end

  def test_reread_flags_need_a_reread_and_push_takes_none
    [%w[--since plan.json], %w[--pushed x], %w[--reread --drafted], %w[--reread --push x]].each do |flags|
      _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7', *flags], runner: ->(*) { flunk }) }

      assert_equal 1, status, flags.join(' ')
    end
  end
end
