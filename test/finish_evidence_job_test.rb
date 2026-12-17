# frozen_string_literal: true

require_relative 'finish_test'
require 'shaka/finish/reread'
require 'yaml'

# Each Finish publication reruns the job that writes shaka/evidence, adding a check run with its own link.
class FinishEvidenceJobTest < Minitest::Test
  VALIDATE = { 'name' => 'validate', 'bucket' => 'pass', 'link' => 'https://ci/1' }.freeze

  RUNS = 'https://github.com/acme/app/actions/runs'

  def job(bucket, number) = { 'name' => 'shaka-evidence', 'bucket' => bucket, 'link' => "#{RUNS}/#{number}/job/1" }

  def plan(*checks)
    Shaka::Finish.new(FinishTest::PULL, default_branch: 'main', checks: [VALIDATE, *checks], reread: true).plan
                 .merge('merge_base' => 'c' * 40)
  end

  def test_reruns_of_the_evidence_job_do_not_ask_for_a_refresh
    before = plan(job('pass', 1))
    after = plan(job('pass', 1), job('cancel', 2), job('pending', 3))

    assert_equal 'continue', Shaka::Finish::Reread.decide(before, after)['action']
    assert_equal({ 'pass' => 2, 'cancel' => 1, 'pending' => 1 }, after.dig('hosted_checks', 'counts'))
    assert_equal [{ 'name' => 'shaka-evidence', 'link' => "#{RUNS}/3/job/1" }], after.dig('hosted_checks', 'pending')
  end

  # A failed run can leave the status unwritten, which a finish has to report.
  def test_a_failed_evidence_job_is_reported_and_asks_for_a_refresh
    after = plan(job('fail', 2))

    assert_equal 'refresh', Shaka::Finish::Reread.decide(plan(job('pass', 1)), after)['action']
    assert_equal [{ 'name' => 'shaka-evidence', 'link' => "#{RUNS}/2/job/1" }], after.dig('hosted_checks', 'failed')
  end

  # Another CI system can use the same name; only this repository's own workflow run is Shaka's.
  def test_a_check_from_elsewhere_with_the_same_name_is_kept
    ['https://ci.example/builds/2', 'https://github.com/other/app/actions/runs/2/job/1', ''].each do |link|
      after = plan(job('pending', 2).merge('link' => link))

      assert_equal 'refresh', Shaka::Finish::Reread.decide(plan, after)['action']
      assert_equal [{ 'name' => 'shaka-evidence', 'link' => link }], after.dig('hosted_checks', 'pending')
    end
  end

  def test_the_job_name_matches_the_packaged_workflow
    workflow = File.expand_path('../skills/shaka/config/shaka-evidence.yml', __dir__)

    assert_equal [Shaka::Finish::EVIDENCE_JOB], YAML.safe_load_file(workflow).fetch('jobs').keys
  end

  def test_another_check_that_changes_still_asks_for_a_refresh
    other = { 'name' => 'lint', 'bucket' => 'pass', 'link' => 'https://ci/2' }

    assert_equal 'refresh', Shaka::Finish::Reread.decide(plan, plan(other))['action']
  end
end
