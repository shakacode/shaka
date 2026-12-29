# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'

class WindowsWorkflowTest < Minitest::Test
  PIN = /\A[0-9a-f]{40}\z/
  AFTER_RUBY = "!cancelled() && steps.ruby.outcome == 'success'"

  def setup
    @path = File.expand_path('../.github/workflows/windows.yml', __dir__)
    @workflow = YAML.load_file(@path)
    @validate = YAML.load_file(File.expand_path('../.github/workflows/validate.yml', __dir__))
    @job = @workflow.fetch('jobs').fetch('exercise')
    @steps = @job.fetch('steps')
  end

  # Pull requests use the steadier image. Merged commits and the nightly suite use the newest one.
  def test_only_pull_requests_run_on_the_older_image
    assert_equal "${{ github.event_name == 'pull_request' && 'windows-2022' || 'windows-latest' }}",
                 @job.fetch('runs-on')
    assert_equal 'windows-latest', @workflow.dig('jobs', 'suite', 'runs-on')
  end

  # Pull requests read gem caches only from main, whose own parts save none for windows-2022.
  def test_main_saves_the_gem_cache_the_pull_request_parts_need
    job = @workflow.dig('jobs', 'pull-request-gems')
    fallback = @steps.find { |step| step['if'] == "steps.quick-ruby.outcome == 'failure'" }

    assert_equal "github.event_name == 'push' && github.ref == 'refs/heads/main'", job['if']
    assert_equal 'windows-2022', job['runs-on']
    assert_equal fallback.slice('uses', 'with'), job.fetch('steps').last
    assert_equal @steps.first(2), job.fetch('steps').first(2)
  end

  def test_runs_the_quick_steps_and_fails_when_a_step_fails
    on = @workflow['on'] || @workflow[true]

    assert_includes on.keys, 'pull_request'
    assert_equal ['main'], on.dig('push', 'branches')
    refute @job.key?('continue-on-error')
    assert_equal 'read', @workflow.dig('permissions', 'contents')
    refute @workflow.key?('services')
  end

  def test_pins_the_same_checkout_and_ruby_actions_as_validate
    suite = @workflow.dig('jobs', 'suite', 'steps')

    assert_equal [uses(suite, 'actions/checkout')], validate_uses('actions/checkout')
    assert_equal [uses(@steps, 'ruby/setup-ruby')], validate_uses('ruby/setup-ruby')
    assert_match PIN, pin(suite, 'actions/checkout')
    assert_match PIN, pin(@steps, 'ruby/setup-ruby')
  end

  def test_a_failing_step_fails_the_check
    allowed = all_steps.select { |step| step.key?('continue-on-error') }
    assert_equal(%w[quick-ruby quick-ruby], allowed.map { |step| step['id'] })
  end

  def test_later_steps_still_run_after_an_earlier_failure_once_ruby_is_set_up
    later = @steps.drop(ruby_index + 1)

    assert(later.all? { |step| step['if'].start_with?("${{ #{AFTER_RUBY}") })
  end

  def test_names_the_suite_file_windows_ruby_cannot_load
    assert_includes File.read(@path), 'test/local_evaluation_probe_container_test.rb'
    assert_includes File.read(@path), 'pty'
  end

  def test_keeps_checkout_bytes_so_shebangs_stay_what_git_stored
    first = @steps.first
    checkout = @steps.index { |step| step['id'] == 'checkout' }

    assert_includes first.fetch('run'), 'core.autocrlf false'
    assert_operator @steps.index(first), :<, checkout
  end

  def test_reports_on_every_pull_request_and_merge_group_so_main_can_require_it
    on = @workflow['on'] || @workflow[true]

    assert on.key?('merge_group')
    refute on['pull_request'].to_h.key?('paths-ignore')
    refute on['push'].to_h.key?('paths-ignore')
  end

  def test_detects_documentation_changes_like_validate
    assert_equal @validate.dig('env', 'SHAKA_BASE_REF'), @job.dig('env', 'SHAKA_BASE_REF')
    assert_equal detector_run(validate_job.fetch('steps')), detector_run(@steps)
  end

  def test_detects_right_after_the_checkout
    assert_equal @steps.index { |step| step['id'] == 'checkout' } + 1, detector_index
  end

  def test_skips_every_step_after_ruby_setup_for_documentation
    assert(@steps.drop(ruby_index + 1).all? { |step| step['if'].include?("steps.ruby.outcome == 'success'") })
  end

  private

  def all_steps = @workflow.fetch('jobs').values.flat_map { |job| job.fetch('steps') }

  def validate_job = @validate.dig('jobs', 'changes')

  def validate_steps = @validate.fetch('jobs').values.flat_map { it.fetch('steps') }

  def validate_uses(name) = validate_steps.filter_map { it['uses'] }.grep(/\A#{Regexp.escape(name)}@/).uniq

  def ruby_index = @steps.index { |step| step['id'] == 'ruby' }

  def detector_index = @steps.index { |step| step['id'] == 'changes' }

  def detector_run(steps) = steps.find { |step| step['id'] == 'changes' }.fetch('run')

  def uses(steps, name)
    steps.find { |step| step['uses'].to_s.start_with?("#{name}@") }.fetch('uses')
  end

  def exercise_steps = @steps.select { |step| step['run'].to_s.start_with?('ruby bin/windows-exercise') }

  def pin(steps, name) = uses(steps, name).split('@', 2).last.split(' ', 2).first
end
