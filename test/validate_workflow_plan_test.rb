# frozen_string_literal: true

require_relative 'test_helper'
require 'digest'
require 'json'
require 'open3'
require 'yaml'

# Each test shard starts at once and decides alone what to run, so all eight have to reach the same plan.
class ValidateWorkflowPlanTest < Minitest::Test
  RECORDS = { 'new' => '2026-12-27T10:00:30.5Z', 'old' => '2026-12-27T09:00:00.1Z',
              'older' => '2026-12-26T09:00:00Z' }.freeze
  TIMES = '{"AlphaTest":12.345}'

  def setup
    @jobs = YAML.load_file(File.expand_path('../.github/workflows/validate.yml', __dir__)).fetch('jobs')
    @job = @jobs.fetch('test')
    @directory = Dir.mktmpdir('shard-plan')
  end

  def teardown = FileUtils.remove_entry(@directory)

  def test_shards_start_without_waiting_for_another_job
    refute @job.key?('needs')
    refute @job.key?('if')
  end

  def test_shards_skip_everything_but_the_plan_for_documentation
    later = @job.fetch('steps').drop_while { |step| step['id'] != 'changes' }.drop(1)
    unconditional = later.reject { |step| step['if'].to_s.match?(/docs_only != 'true'|durations\.outputs\.key != ''/) }

    assert_equal(%w[plan], unconditional.map { |step| step['id'] })
  end

  def test_shards_detect_documentation_like_the_changes_job
    detectors = @jobs.values_at('changes', 'test').map { |job| step(job, 'changes').fetch('run') }

    assert_equal 1, detectors.uniq.size
  end

  def test_every_shard_reports_its_plan_to_the_validate_job
    expected = (1..8).to_h { |shard| ["shard_#{shard}", "${{ steps.plan.outputs.shard_#{shard} }}"] }

    assert_equal expected, @job['outputs']
  end

  def test_the_plan_names_the_class_times_that_split_the_tests
    assert_equal 'shard_3=class-names', plan('false')
    File.write(File.join(@directory, 'shaka-test-durations.json'), TIMES)

    assert_equal "shard_3=#{Digest::SHA256.hexdigest(TIMES)}", plan('false')
    assert_equal 'shard_3=documentation', plan('true')
  end

  def test_shards_choose_the_newest_class_times_saved_before_the_event
    assert_equal 'key=old', chosen('2026-12-27T10:00:00Z')
    assert_equal 'key=new', chosen('2026-12-27T10:01:00Z')
    assert_equal 'key=', chosen('2026-12-01T00:00:00Z')
  end

  # A shard that starts early would not see this record yet.
  def test_a_record_saved_within_the_second_of_the_event_is_too_new
    assert_equal 'key=old', chosen('2026-12-27T10:00:30Z')
    assert_equal 'key=new', chosen('2026-12-27T10:00:31Z')
  end

  def test_a_push_can_give_its_time_in_another_time_zone
    assert_equal 'key=old', chosen('2026-12-27T00:00:00-10:00')
  end

  def test_an_unreadable_list_of_class_times_falls_back_to_class_names
    assert_empty chosen('2026-12-27T10:00:00Z', listing: 'exit 1')
  end

  private

  def step(job, id) = job.fetch('steps').find { |item| item['id'] == id }

  def plan(docs_only) = run_step('plan', 'DOCS_ONLY' => docs_only, 'SHARD' => '3')

  # A stand-in gh applies the step's own jq filter, its fourth argument, to RECORDS.
  def chosen(event_time, listing: %(exec jq -r "$4" "$RUNNER_TEMP/caches.json"))
    skip 'The step needs the date command of its Linux runner' unless RUBY_PLATFORM.include?('linux')

    rows = RECORDS.map { |key, created_at| { key:, created_at: } }
    File.write(File.join(@directory, 'caches.json'), JSON.generate(actions_caches: rows))
    File.write(File.join(@directory, 'gh'), "#!/bin/sh\n#{listing}\n")
    FileUtils.chmod(0o755, File.join(@directory, 'gh'))
    run_step('durations', 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}", 'EVENT_TIME' => event_time,
                          'GITHUB_REPOSITORY' => 'owner/name', 'RUNNER_OS' => 'Linux')
  end

  def run_step(id, env)
    written = File.join(@directory, 'github_output')
    File.write(written, '')
    env = { 'BASH_ENV' => nil, 'GITHUB_OUTPUT' => written, 'RUNNER_TEMP' => @directory }.merge(env)
    output, status = Open3.capture2e(env, 'bash', '-eo', 'pipefail', '-c', step(@job, id).fetch('run'))
    assert_predicate status, :success?, output
    File.read(written).strip
  end
end
