# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/host_round_fixture'
require_relative 'support/review_depth_fixture'

class LocalReviewHostRoundTest < Minitest::Test
  include HostRoundFixture
  include ReviewDepthFixture

  # Break caught: a round without `evidence` names Claude as launched and shortens the hosted review.
  def test_recorded_council_reports_reach_the_comment_and_keep_the_hosted_review_full
    with_change do |head|
      council(head)

      assert_includes comment.body, 'codex, claude: reported to Shaka, which did not launch this reviewer; ' \
                                    'T3 council delegate'
      skip 'The hosted review step runs on Linux, and its fake gh is a shell script' if WINDOWS

      assert_equal FULL, depth([posted(comment)], head:)
      # Without the label the same reports get the short pass, so the assertion above can fail.
      strip_evidence
      assert_equal 'shaka', depth([posted(comment)], head:).fetch('depth')
    end
  end

  def test_code_sets_every_field_the_agent_used_to_copy
    with_change('local_max_rounds' => 4) do |head|
      result = recorded(head, 'claude')
      expected = { 'evidence' => 'host_report', 'prompt_source' => 'Shaka default', 'criteria_ref' => @base,
                   'coverage' => 'T3 council delegate', 'review_policy' => result.fetch('review_policy') }

      assert_equal expected, rounds.first.slice(*expected.keys)
      assert_match(/\A\h{64}\z/, rounds.first.fetch('settings'))
      assert_equal [@base, 4], JSON.parse(saved).values_at('base', 'local_max_rounds')
    end
  end

  # Break caught: a second write after the round was saved could fail and report it as not recorded.
  def test_recording_writes_the_ledger_once
    with_change do |head|
      ledger = Shaka::LocalReviewLedger.new(@ledger)
      writes = 0
      ledger.define_singleton_method(:write) { |content| super(content).tap { writes += 1 } }
      ledger.append_host!(base: @base, round: { 'head' => head, 'reviewer' => 'anthropic/claude',
                                                'evidence' => 'host_report',
                                                'report' => written_report(head, 'claude', 0) })
      assert_equal [1, 1], [writes, rounds.size]
    end
  end

  def test_the_result_names_the_round_and_the_kept_report
    with_change do |head|
      result = recorded(head, 'claude')

      assert_equal ['reported', 1, File.realpath(@ledger)], result.values_at('status', 'round', 'ledger')
      assert_equal File.read(written_report(head, 'claude', 0)), File.read(result.fetch('report'))
      assert_includes result.fetch('report'), '/reports/'
    end
  end

  def test_a_report_without_its_attestation_is_not_recorded
    with_change do |head|
      arguments = check_arguments(head, 'codex')
      File.write(arguments[6], "No attestation\n")
      status, result = review(*arguments)

      assert_equal 1, status
      assert_nil saved
      assert_includes result.fetch('reason'), 'no matching current-head review attestation'
    end
  end

  # Separate processes, because each `review check` is one.
  def test_two_reports_recorded_at_once_are_both_kept
    with_change do |head|
      runs = %w[codex claude].map do |reviewer|
        Process.spawn(*SHAKA_COMMAND, 'review', *check_arguments(head, reviewer), out: File::NULL)
      end
      runs.each { |pid| assert_predicate Process.wait2(pid).last, :success? }
      assert_equal(%w[claude codex], rounds.map { |round| round.dig('reviewer', 'cli') }.sort)
    end
  end

  def test_a_report_cannot_join_after_triage
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      triage(finding('dismissed', note: 'Text is right'))

      assert_includes refused(head, 'codex'), 'already recorded'
    end
  end

  def test_plain_check_writes_nothing
    with_change do |head|
      status, plain = review(*plain_arguments(head))

      assert_equal [0, 'reported', false], [status, plain.fetch('status'), plain.key?('ledger')]
      assert_nil saved
    end
  end

  def test_ledger_options_are_checked_before_anything_runs
    with_change do |head|
      plain = plain_arguments(head)

      assert_includes review(*plain, '--base', @base).last, '--base works only with --ledger'
      assert_includes review(*plain, '--ledger', @ledger).last, '--base is required with --ledger'
      assert_includes refused(head, 'codex', ledger: File.join(@root, 'rounds.json')), 'outside the candidate checkout'
    end
  end

  private

  def council(head)
    recorded(head, 'codex')
    recorded(head, 'claude', findings: 1)
    triage(finding('dismissed', note: 'Text is right'))
  end

  def strip_evidence
    content = JSON.parse(saved)
    content['rounds'].each { |round| round.delete('evidence') }
    File.write(@ledger, JSON.generate(content))
  end

  # The command as every existing caller runs it.
  def plain_arguments(head) = check_arguments(head, 'codex').take(13)

  def posted(part)
    { 'user' => { 'login' => 'author' }, 'html_url' => REPORT_URL,
      'body' => "<!-- shaka:reply:#{part.key} -->\n#{part.body}" }
  end
end
