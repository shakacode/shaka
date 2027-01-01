# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'

# merge.qa_timing: after_merge lets a flagged PR merge, and labels it so QA can find it afterwards.
class CliPostMergeQaTest < Minitest::Test
  include CliRequiredLabelsFixture

  OPEN_PULL = <<~FAKE_GH
    if ARGV[0, 2] == %w[api repos/owner/repo/pulls/1]
      puts JSON.generate('state' => 'open', 'head' => { 'sha' => 'a' * 40 }, 'base' => { 'sha' => 'b' * 40 })
      exit 0
    end
  FAKE_GH

  def test_a_flagged_pr_merges_without_qa_approval
    with_timing('after_merge') do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  def test_before_merge_still_waits_for_qa_approval
    with_timing('before_merge') do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_a_hold_label_still_stops_a_flagged_pr
    with_timing('after_merge') do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: 'hold'))

      refute_predicate status, :success?
      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end

  def test_a_hold_added_during_the_last_check_read_stops_submission
    hold_on_checks = "File.write(ENV.fetch('QA_LATE_HOLD'), 'held') if ARGV[0, 2] == %w[pr checks]\n"
    with_timing('after_merge', prefix: hold_on_checks) do |root, ref, mutation|
      env = qa_env(labels: '').merge('QA_LATE_HOLD' => File.join(root, 'new-hold'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end

  def test_the_merge_handoff_releases_an_earlier_qa_wait
    with_timing('after_merge') do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(labels: 'awaiting-qa').merge('ATTENTION_LABEL' => written)
      output, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD,
                                          '--root', root, '--ref', ref, root:, env:)

      assert_predicate status, :success?, error
      assert_equal 'merge', JSON.parse(output).fetch('state')
      assert_includes File.read(written), 'awaiting-merge-approval'
      assert_equal 'awaiting-qa', File.read("#{written}-deleted")
    end
  end

  def test_the_handoff_reports_recorded_qa_with_no_pending_label
    with_timing('after_merge') do |root, ref, _mutation|
      output, error, = run_command('handoff', 'owner/repo', '1', '--head', HEAD, '--qa-required',
                                   '--root', root, '--ref', ref, root:, env: qa_env(labels: ''))
      report = JSON.parse(output)

      assert report.fetch('qaRequired'), error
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

  def with_timing(timing, prefix: '')
    with_merge_repository(merge_policy.merge('qa_timing' => timing)) do |root, ref, mutation|
      qa_github(root, prefix:)
      yield root, ref, mutation
    end
  end
end
