# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'evidence_fixture'
require_relative 'local_review_comment_test'
require_relative 'support/review_depth_fixture'
require 'shaka/prompt_show'

# Reports from reviewers Shaka did not launch, recorded through the real `review check --ledger`.
module HostRoundFixture
  include EvidenceFixture

  REPOSITORY = 'shakacode/shaka'

  private

  # A trusted base, a change on it, and a directory outside the checkout for the ledger and reports.
  def with_change(review = {})
    with_checkout('review' => review_policy(review)) do |root, _first|
      Dir.mktmpdir('shaka-host-rounds') do |outside|
        @root = root
        @base = change('trusted', file: 'AGENTS.md')
        @outside = outside
        @ledger = File.join(outside, 'rounds.json')
        yield change('first')
      end
    end
  end

  def change(text, file: 'lib.rb')
    File.write(File.join(@root, file), "puts '#{text}'\n")
    git(@root, 'add', file)
    commit(@root)
    git(@root, 'rev-parse', 'HEAD')
  end

  def written_report(head, reviewer, findings)
    path = File.join(@outside, "#{head[0, 7]}-#{reviewer}.md")
    provider = { 'codex' => 'openai', 'claude' => 'anthropic' }.fetch(reviewer)
    File.write(path, "Review by #{reviewer}.\n\n" \
                     "REVIEWED #{head} BY #{provider}/#{reviewer} EFFORT medium FINDINGS #{findings}\n")
    path
  end

  def check_arguments(head, reviewer, findings: 0, base: @base, ledger: @ledger)
    ['check', '--head', head, '--reviewer', reviewer, '--report', written_report(head, reviewer, findings),
     '--root', @root, '--settings-ref', @base, '--repository', REPOSITORY,
     '--base', base, '--ledger', ledger, '--coverage', 'T3 council delegate']
  end

  def review(*arguments)
    status = nil
    output, error = capture_io { status = Shaka::LocalReview.run(arguments) }
    [status, output.start_with?('{') ? JSON.parse(output) : error]
  end

  def recorded(head, reviewer, **)
    status, result = review(*check_arguments(head, reviewer, **))
    assert_equal 0, status, result
    result
  end

  def refused(head, reviewer, **)
    before = saved
    status, result = review(*check_arguments(head, reviewer, **))
    assert_equal 1, status
    assert_equal 'not_completed', result.fetch('status')
    assert_same_file(before)
    result.fetch('reason')
  end

  def assert_same_file(before) = before ? assert_equal(before, saved) : assert_nil(saved)

  def saved = (File.binread(@ledger) if File.exist?(@ledger))

  def rounds = JSON.parse(File.read(@ledger)).fetch('rounds')

  def triage(*findings) = Shaka::LocalReviewLedger.new(@ledger).record!({ 'findings' => findings })

  def finding(disposition, **extra)
    { 'id' => 'F1', 'summary' => 'Wrong text', 'class' => 'defect', 'disposition' => disposition,
      'reviewers' => { 'claude' => '1' } }.merge(extra.transform_keys(&:to_s))
  end

  # What stands between a new commit and its delegates: nil when the prompt can be written.
  def prompt_refusal(head, base: @base)
    status = nil
    _output, error = capture_io do
      status = Shaka::PromptShow.run(['show', 'review', '--filled', '--root', @root, '--ref', @base, '--head', head,
                                      '--base', base, '--reviewer', 'claude', '--ledger', @ledger, '--council',
                                      '--repository', REPOSITORY, '--format', 'json'])
    end
    error unless status.zero?
  end

  def comment
    content = Shaka::LocalReviewBundle.resolve(JSON.parse(File.read(@ledger)), @outside)
    Shaka::LocalReviewLoopComment.new(content, subject: ->(_) { 'S' }).parts.first
  end
end

class LocalReviewHostRoundTest < Minitest::Test
  include HostRoundFixture
  include ReviewDepthFixture

  # Break caught: a round without `evidence` names Claude as launched and shortens the hosted review.
  def test_recorded_council_reports_reach_the_comment_and_keep_the_hosted_review_full
    with_change do |head|
      council(head)

      assert_includes comment.body, 'codex, claude: reported to Shaka, which did not launch this reviewer; ' \
                                    'T3 council delegate'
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

# A later commit, refused both before its delegates start and when a report arrives anyway.
class LocalReviewHostRoundNextCommitTest < Minitest::Test
  include HostRoundFixture

  def test_the_next_commit_waits_for_the_last_findings_to_be_settled
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      fixed = change('second')
      assert_refused_twice(fixed, "Record round 1's findings")
      triage(finding('open'))
      assert_refused_twice(fixed, 'Finding F1')
      triage(finding('fixed', commit: fixed))

      assert_nil prompt_refusal(fixed)
      assert_equal 2, recorded(fixed, 'claude').fetch('round')
    end
  end

  def test_a_commit_without_the_recorded_fix_is_refused
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      triage(finding('fixed', commit: change('second')))
      git(@root, 'switch', '--quiet', '--detach', head)

      assert_refused_twice(change('third'), 'does not build on')
    end
  end

  # Break caught: the comment kept the older, higher limit.
  def test_a_lowered_limit_stops_the_next_council_and_reaches_the_comment
    with_lowered_limit do |later|
      assert_includes prompt_refusal(later), 'round cap (1) reached'
      assert_equal 1, saved_limit
    end
  end

  # Break caught: a reached limit hid that the base had moved, which needs a fresh file instead.
  def test_a_moved_base_is_reported_before_the_limit
    with_lowered_limit do |later, reviewed|
      assert_includes prompt_refusal(later, base: reviewed), 'This ledger uses base'
      assert_equal 5, saved_limit
    end
  end

  # Break caught: the refused check saved the lowered limit, although nothing was recorded.
  def test_a_report_past_a_lowered_limit_leaves_the_file_unchanged
    with_lowered_limit { |later| assert_includes refused(later, 'claude'), 'round cap (1) reached' }
  end

  def test_a_limit_removed_from_settings_stops_neither_step
    with_change do |head|
      recorded(head, 'claude')
      File.write(@ledger, JSON.generate(JSON.parse(saved).merge('local_max_rounds' => 1)))
      later = change('second')

      assert_nil prompt_refusal(later)
      assert_equal 2, recorded(later, 'claude').fetch('round')
    end
  end

  private

  # One commit reviewed under a limit of 5, with the settings now allowing 1.
  def with_lowered_limit
    with_change('local_max_rounds' => 1) do |head|
      recorded(head, 'claude')
      File.write(@ledger, JSON.generate(JSON.parse(saved).merge('local_max_rounds' => 5)))
      yield change('second'), head
    end
  end

  def saved_limit = JSON.parse(saved).fetch('local_max_rounds')

  def assert_refused_twice(head, reason)
    assert_includes prompt_refusal(head).to_s, reason
    assert_includes refused(head, 'claude'), reason
  end
end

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
