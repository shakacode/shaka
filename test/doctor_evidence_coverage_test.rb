# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'

class DoctorEvidenceCoverageTest < Minitest::Test
  ACTIVE = [{ path: '.github/workflows/shaka-evidence.yml', state: 'active' }].freeze
  RULE = { type: 'required_status_checks',
           parameters: { required_status_checks: [{ context: 'shaka/evidence' }] } }.freeze

  def coverage(workflows: ACTIVE, classic: nil, rules: [])
    target = { name: 'release/v1', refUpdateRule: classic }
    list = { workflows:, total_count: workflows.size } if workflows
    responses = [list, { data: { repository: { target: } } }, rules, { id: 42 }]
    @calls = []
    Shaka::Doctor::EvidenceCoverage.new(runner(responses), base: 'release/v1').call
  end

  def runner(responses)
    lambda do |argv|
      @calls << argv
      value = responses.shift
      next ['', 'HTTP 403: Upgrade to GitHub Pro or make this repository public', false] if value == :plan

      value ? [JSON.generate(value), '', true] : ['', 'HTTP 403', false]
    end
  end

  def test_workflow_alone_does_not_require_the_status
    result = coverage
    assert_includes result[:summary], 'active, shaka/evidence optional'
    assert_includes result[:guidance], 'opt in'
    assert_includes result[:guidance], 'optional on merge queues'
    assert_includes @calls[1], 'ref=refs/heads/release/v1'
    assert_includes @calls[2].last, 'release%2Fv1'
  end

  def test_classic_or_ruleset_protection_can_require_the_status
    assert_includes coverage(rules: [RULE])[:summary], 'shaka/evidence required'
    assert_includes coverage(classic: { requiredStatusCheckContexts: ['shaka/evidence'] })[:summary], 'required'
  end

  def test_the_required_status_must_come_from_the_workflow
    rule = { type: 'required_status_checks', parameters: { required_status_checks: [
      { context: 'shaka/evidence', integration_id: 123 }
    ] } }
    assert_includes coverage(rules: [rule])[:summary], 'another app'
    assert_equal 'degraded', coverage(rules: [rule])[:status]
    rule[:parameters][:required_status_checks].first[:integration_id] = 42
    assert_equal 'healthy', coverage(rules: [rule])[:status]
    assert_queue_warning(rule)
  end

  def test_missing_source_is_unknown
    assert_includes coverage(rules: [RULE])[:summary], 'source unknown'
  end

  def assert_queue_warning(rule)
    queued = coverage(rules: [rule, { type: 'merge_queue' }])
    assert_equal 'degraded', queued[:status]
    assert_includes queued[:guidance], 'optional on merge queues'
  end

  def test_a_plan_without_rulesets_leaves_only_classic_protection
    assert_includes coverage(rules: :plan)[:summary], 'shaka/evidence optional'
  end

  def test_unavailable_reads_do_not_establish_absence
    assert_includes coverage(workflows: [], rules: nil)[:summary], 'absent, shaka/evidence unknown'
    assert_includes coverage(workflows: nil)[:summary], 'unknown, shaka/evidence optional'
  end
end
