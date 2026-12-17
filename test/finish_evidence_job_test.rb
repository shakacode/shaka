# frozen_string_literal: true

require_relative 'finish_test'
require 'shaka/finish/reread'

# Each Finish publication reruns the job that writes shaka/evidence, adding a check run with its own link.
class FinishEvidenceJobTest < Minitest::Test
  VALIDATE = { 'name' => 'validate', 'bucket' => 'pass', 'link' => 'https://ci/1' }.freeze

  def job(bucket, number) = { 'name' => 'shaka-evidence', 'bucket' => bucket, 'link' => "https://run/#{number}" }

  def plan(*checks)
    Shaka::Finish.new(FinishTest::PULL, default_branch: 'main', checks: [VALIDATE, *checks], reread: true).plan
                 .merge('merge_base' => 'c' * 40)
  end

  def test_reruns_of_the_evidence_job_do_not_ask_for_a_refresh
    before = plan(job('pass', 1))
    after = plan(job('pass', 1), job('cancel', 2), job('pending', 3))

    assert_equal 'continue', Shaka::Finish::Reread.decide(before, after)['action']
    assert_empty after.dig('hosted_checks', 'pending')
    assert_equal 1, after.dig('hosted_checks', 'total')
  end

  # A failed run can leave the status unwritten, which a finish has to report.
  def test_a_failed_evidence_job_is_reported_and_asks_for_a_refresh
    after = plan(job('fail', 2))

    assert_equal 'refresh', Shaka::Finish::Reread.decide(plan(job('pass', 1)), after)['action']
    assert_equal [{ 'name' => 'shaka-evidence', 'link' => 'https://run/2' }], after.dig('hosted_checks', 'failed')
  end

  def test_another_check_that_changes_still_asks_for_a_refresh
    other = { 'name' => 'lint', 'bucket' => 'pass', 'link' => 'https://ci/2' }

    assert_equal 'refresh', Shaka::Finish::Reread.decide(plan, plan(other))['action']
  end
end
