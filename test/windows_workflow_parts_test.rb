# frozen_string_literal: true

require_relative 'test_helper'
require 'open3'
require 'yaml'
require_relative '../.github/windows/product_tests'

# The Windows exercise is split among matrix parts, and the required `windows` check joins their results.
class WindowsWorkflowPartsTest < Minitest::Test
  SECTIONS = (%w[commands cursor doctor product setup-tests installs] + WindowsProductTests::GROUPS.keys).freeze
  UPSTREAM = "(github.event_name != 'schedule' || github.repository == 'shakacode/shaka')"
  RESULTS = { 'success' => true, 'failure' => false, 'cancelled' => false, 'skipped' => false, '' => false }.freeze

  def setup
    @jobs = YAML.load_file(File.expand_path('../.github/workflows/windows.yml', __dir__)).fetch('jobs')
    @steps = @jobs.dig('exercise', 'steps').select { |step| step['run'].to_s.include?('bin/windows-exercise') }
  end

  def test_the_parts_together_run_every_section_once
    lines = @steps.flat_map { |step| step['run'].lines }.grep(%r{ruby bin/windows-exercise })
    assert_equal SECTIONS.sort, lines.flat_map { |line| line.split('||').first.split.drop(2) }.sort
  end

  def test_checkout_runs_both_checks_and_propagates_either_failure
    script = @steps.find { |step| step['if'].include?("'checkout'") }.fetch('run')
    checks = %w[bin/check-docs-navigation bin/windows-exercise]
    stub = 'ruby() { echo "$1"; test "$1" != "$FAIL"; }'
    ['none', *checks].each do |failure|
      output, status = Open3.capture2e({ 'FAIL' => failure }, 'bash', '-eo', 'pipefail', '-c', "#{stub}\n#{script}")
      assert_equal checks, output.lines.grep(%r{^bin/}).map(&:strip).sort
      assert_includes output, "::error::#{failure} failed" unless failure == 'none'
      assert_equal failure == 'none', status.success?, failure
    end
  end

  # A part no step names would start a runner that checks nothing and still pass.
  def test_every_part_runs_a_section_and_no_step_names_an_unknown_part
    named = @steps.map { |step| step['if'][/matrix\.part == '(\w+)'/, 1] }

    assert_equal @jobs.dig('exercise', 'strategy', 'matrix', 'part').sort, named.uniq.sort
  end

  def test_one_failing_part_does_not_cancel_the_others
    refute @jobs.dig('exercise', 'strategy', 'fail-fast')
  end

  def test_the_required_check_reports_whenever_the_parts_should_have_run
    assert_equal ['exercise', "always() && #{UPSTREAM}"], @jobs['windows'].values_at('needs', 'if')
    assert_equal UPSTREAM, "(#{@jobs.dig('exercise', 'if')})"
  end

  def test_the_required_check_passes_only_when_every_part_passed
    step = @jobs.dig('windows', 'steps', 0)

    assert_equal({ 'EXERCISE_RESULT' => '${{ needs.exercise.result }}' }, step['env'])
    RESULTS.each do |result, passes|
      output, status = Open3.capture2e({ 'EXERCISE_RESULT' => result }, 'bash', '-c', step['run'])
      assert_equal passes, status.success?, "#{result.inspect}: #{output}"
    end
  end
end
