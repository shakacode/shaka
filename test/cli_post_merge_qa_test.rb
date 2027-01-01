# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'
require_relative 'settings_preview_fixture'
require 'shaka/task_qa'

# A repository that chose when QA tests a flagged PR.
module QaTimingFixture
  include CliRequiredLabelsFixture

  def with_timing(timing, prefix: '')
    with_merge_repository(merge_policy.merge('qa_timing' => timing)) do |root, ref, mutation|
      qa_github(root, prefix:)
      yield root, ref, mutation
    end
  end

  HOLD_ON_LABEL = "File.write(ENV.fetch('QA_LATE_HOLD'), 'held') if ARGV.include?('POST') && " \
                  "ARGV[1] == 'repos/owner/repo/issues/1/labels'\n"

  def refused(...)
    _, error, status = run_merge(...)
    refute_predicate status, :success?
    error
  end
end

# merge.qa_timing: after_merge lets a flagged PR merge, and labels it so QA can find it afterwards.
class CliPostMergeQaTest < Minitest::Test
  include QaTimingFixture

  # A PR recorded before the team chose after_merge carries no label until now.
  def test_a_flagged_pr_merges_without_approval_and_gains_a_missing_label
    { '' => true, 'qa-required' => false }.each do |labels, added|
      with_timing('after_merge') do |root, ref, mutation|
        written = File.join(root, 'label-write')
        _, error, = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels:).merge('ATTENTION_LABEL' => written))

        assert_path_exists mutation, error
        assert_equal added, File.exist?(written) && File.read(written).include?('qa-required')
      end
    end
  end

  def test_a_hold_selected_outside_the_team_settings_cannot_use_the_qa_label
    with_timing('after_merge') do |root, ref, _mutation|
      error = assert_raises(Shaka::Error) do
        Shaka::TaskQa.policy(nil, root:, ref:, hold: Shaka::MergeHold.new(['QA-Required']))
      end
      assert_includes error.message, 'after_merge'
    end
  end

  def test_a_label_github_refuses_stops_the_merge_so_qa_cannot_miss_it
    refuse = "abort 'gh: denied (HTTP 403)' if ARGV[1] == 'repos/owner/repo/issues/1/labels' && ARGV.include?('POST')\n"
    with_timing('after_merge', prefix: refuse) do |root, ref, mutation|
      refused(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      refute_path_exists mutation
    end
  end

  def test_a_label_github_does_not_confirm_stops_the_merge
    silent = "puts('[]') || exit if ARGV[1] == 'repos/owner/repo/issues/1/labels' && ARGV.include?('POST')\n"
    with_timing('after_merge', prefix: silent) do |root, ref, mutation|
      error = refused(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      assert_includes error, 'did not confirm the qa-required label'
      refute_path_exists mutation
    end
  end

  def test_before_merge_still_waits_for_qa_approval
    with_timing('before_merge') do |root, ref, mutation|
      error = refused(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_a_hold_label_still_stops_a_flagged_pr
    with_timing('after_merge') do |root, ref, mutation|
      error = refused(root, ref, mutation, *CONFIRMED, env: qa_env(labels: 'hold,qa-required'))

      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end

  def test_a_hold_added_while_shaka_writes_the_label_stops_submission
    with_timing('after_merge', prefix: HOLD_ON_LABEL) do |root, ref, mutation|
      env = qa_env(labels: '').merge('QA_LATE_HOLD' => File.join(root, 'new-hold'),
                                     'ATTENTION_LABEL' => File.join(root, 'label-write'))
      error = refused(root, ref, mutation, *CONFIRMED, env:)

      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end
end

# The team's committed timing decides, whatever a selected settings preview says.
class CliQaTimingPreviewTest < Minitest::Test
  include QaTimingFixture
  include SettingsPreviewFixture

  def test_a_preview_cannot_waive_the_teams_approval_wait
    with_preview(team: 'before_merge', preview: 'after_merge') do |root, ref, mutation|
      error = refused(root, ref, mutation, *CONFIRMED, env: qa_env(labels: 'qa-required'))

      assert_includes error, 'qa-approved'
      refute_path_exists mutation
      assert_equal ['qa-approved'], handoff(root, ref).fetch('requiredLabelsPending')
    end
  end

  def test_a_preview_cannot_add_a_wait_the_team_dropped
    with_preview(team: 'after_merge', preview: 'before_merge') do |root, ref, mutation|
      refute handoff(root, ref).key?('requiredLabelsPending')
      _, error, = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: 'qa-required'))

      assert_path_exists mutation, error
    end
  end

  private

  def with_preview(team:, preview:)
    with_timing(team) do |root, ref, mutation|
      data = settings(root)
      data['merge']['qa_timing'] = preview
      select_preview(root, write_settings(root, data), default_ref: ref)
      yield root, ref, mutation
    end
  end

  def handoff(root, ref)
    output, = run_command('handoff', 'owner/repo', '1', '--head', HEAD, '--qa-required', '--root', root, '--ref', ref,
                          root:, env: qa_env(labels: 'qa-required'))
    JSON.parse(output)
  end
end

class CliPostMergeQaHandoffTest < Minitest::Test
  include QaTimingFixture

  LOG_POSTS = <<~FAKE_GH
    if ARGV[1] == 'repos/owner/repo/issues/1/labels' && ARGV.include?('POST')
      File.write(ENV.fetch('POSTED'), posted = $stdin.read, mode: 'a')
      puts JSON.generate(JSON.parse(posted).fetch('labels').map { |name| { 'name' => name } })
      exit 0
    end
  FAKE_GH
  OPEN_PULL = <<~FAKE_GH
    if ARGV[0, 2] == %w[api repos/owner/repo/pulls/1]
      puts JSON.generate('state' => 'open', 'head' => { 'sha' => 'a' * 40 }, 'base' => { 'sha' => 'b' * 40 })
      exit 0
    end
  FAKE_GH

  def test_the_merge_handoff_releases_an_earlier_qa_wait
    with_timing('after_merge') do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(labels: 'awaiting-qa,qa-required').merge('ATTENTION_LABEL' => written)
      output, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD,
                                          '--root', root, '--ref', ref, root:, env:)

      assert_predicate status, :success?, error
      assert_equal 'merge', JSON.parse(output).fetch('state')
      assert_includes File.read(written), 'awaiting-merge-approval'
      assert_equal 'awaiting-qa', File.read("#{written}-deleted")
    end
  end

  def test_the_merge_handoff_labels_a_pr_recorded_earlier
    with_timing('after_merge', prefix: LOG_POSTS) do |root, ref, _mutation|
      posted = File.join(root, 'posted')
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD, '--root', root,
                                     '--ref', ref, root:, env: qa_env(labels: '').merge('POSTED' => posted))

      assert_predicate status, :success?, error
      %w[qa-required awaiting-merge-approval].each { |label| assert_includes File.read(posted), label }
    end
  end

  def test_a_hold_added_while_the_handoff_writes_the_label_keeps_the_pr_unready
    with_timing('after_merge', prefix: HOLD_ON_LABEL) do |root, ref, _mutation|
      written = File.join(root, 'label-write')
      env = qa_env(labels: '').merge('QA_LATE_HOLD' => File.join(root, 'new-hold'), 'ATTENTION_LABEL' => written)
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD,
                                     '--root', root, '--ref', ref, root:, env:)

      refute_predicate status, :success?
      assert_match(/hold label "hold"/, error)
      refute_includes File.read(written), 'awaiting-merge-approval'
    end
  end

  def test_the_handoff_reports_recorded_qa_with_no_pending_label
    with_timing('after_merge') do |root, ref, _mutation|
      output, error, = run_command('handoff', 'owner/repo', '1', '--head', HEAD, '--qa-required',
                                   '--root', root, '--ref', ref, root:, env: qa_env(labels: ''))
      report = JSON.parse(output)

      assert report.fetch('qaRequired'), error
      assert_equal 'after_merge', report.fetch('qaTiming')
      refute report.key?('requiredLabelsPending')
    end
  end

  def test_recording_qa_labels_the_pr_only_when_qa_follows_the_merge
    { 'after_merge' => true, 'before_merge' => false }.each do |timing, labeled|
      with_timing(timing, prefix: OPEN_PULL) do |root, ref, _mutation|
        written = File.join(root, 'label-write')
        output, error, status = record_qa(root, ref, 'ATTENTION_LABEL' => written)

        assert_predicate status, :success?, error
        assert_equal labeled, JSON.parse(output).key?('label'), timing
        assert_equal labeled, File.exist?(written) && File.read(written).include?('qa-required'), timing
      end
    end
  end

  private

  # record-qa runs no gh from the target checkout and refuses to start outside it, so gh is copied elsewhere.
  def record_qa(root, ref, env)
    Dir.mktmpdir('record-qa-tools') do |bin|
      FileUtils.cp(File.join(root, 'fake-bin', 'gh'), bin, preserve: true)
      path = [bin, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
      Open3.capture3(qa_env.merge(env, 'PATH' => path), *COMMAND, 'record-qa', 'owner/repo', '1',
                     '--head', HEAD, '--root', root, '--ref', ref, chdir: root)
    end
  end
end
