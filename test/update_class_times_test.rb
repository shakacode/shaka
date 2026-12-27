# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'open3'

# Runs a copy of bin/update-class-times against a stand-in gh, so the committed list stays as it is.
class UpdateClassTimesTest < Minitest::Test
  # Prints ARTIFACTS for `gh api`. For `gh run download RUN ... --dir DIR`, copies that run's files, then
  # fails when the run is named in FAILING.
  GH = <<~SH
    #!/bin/sh
    [ "$1" = api ] && { printf '%s' "$ARTIFACTS"; exit 0; }
    mkdir -p "$7" && cp -R "$FILES/$3/." "$7"
    [ "$3" != "$FAILING" ] || { echo "connection reset" >&2; exit 1; }
  SH

  def setup
    skip 'The stand-in gh is a shell script' if Gem.win_platform?

    @root = Dir.mktmpdir('update-class-times')
    FileUtils.mkdir_p(%w[bin fake test/support].map { |path| File.join(@root, path) })
    %w[bin/update-class-times test/support/worker_plan.rb].each do |path|
      FileUtils.cp(File.expand_path("../#{path}", __dir__), File.join(@root, path))
    end
    File.write(File.join(@root, 'fake/gh'), GH, perm: 0o755)
  end

  def teardown = @root && FileUtils.remove_entry(@root)

  def test_it_writes_the_newest_run_on_main_and_leaves_out_the_shortest_classes
    measured('4', 1..8, 9.0)
    measured('3', 1..8, 3.14)
    measured('2', 1..8, 2.0)
    output, status = update([%w[4 topic], %w[3 main], %w[2 main]])

    assert_predicate status, :success?, output
    assert_equal (1..8).to_h { |shard| ["Shard#{shard}Test", 3.1] }, times
  end

  def test_it_ignores_a_fork_whose_branch_is_called_main
    measured('2', 1..8, 9.0)
    measured('1', 1..8, 2.0)
    output, status = update([%w[2 main fork], %w[1 main]])

    assert_predicate status, :success?, output
    assert_equal [2.0], times.values.uniq
  end

  # Run 3 leaves one file behind and run 2 lacks that one, so a shared folder would hold a mixed set of eight.
  def test_files_from_different_runs_never_mix
    measured('3', 1..1, 9.0)
    measured('2', 2..8, 5.0)
    measured('1', 1..8, 2.0)
    output, status = update([%w[3 main], %w[2 main], %w[1 main]], failing: '3')

    assert_predicate status, :success?, output
    assert_includes output, 'Skipped run 3: 1 of 8 files. connection reset'
    assert_includes output, 'Skipped run 2: 7 of 8 files.'
    assert_equal [2.0], times.values.uniq
  end

  def test_it_writes_nothing_without_a_complete_run
    measured('2', 2..8, 2.0)

    refute_predicate update([%w[2 main]]).last, :success?
    refute_predicate update([]).last, :success?
    refute_path_exists File.join(@root, 'test/support/class_times.json')
  end

  private

  def measured(run, shards, seconds)
    shards.each do |shard|
      directory = File.join(@root, 'files', run, "test-durations-shard-#{shard}")
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, "shard-#{shard}-durations.json"),
                 JSON.generate("Shard#{shard}Test" => seconds, "Tiny#{shard}Test" => 0.1))
    end
  end

  def update(runs, failing: '')
    artifacts = runs.map do |id, branch, fork|
      { expired: false, workflow_run: { id: Integer(id), head_branch: branch, repository_id: 1,
                                        head_repository_id: fork ? 2 : 1 } }
    end
    env = { 'PATH' => "#{File.join(@root, 'fake')}:#{ENV.fetch('PATH')}", 'FAILING' => failing,
            'ARTIFACTS' => JSON.generate(artifacts:), 'FILES' => File.join(@root, 'files') }
    Open3.capture2e(env, RbConfig.ruby, File.join(@root, 'bin/update-class-times'))
  end

  def times = JSON.parse(File.read(File.join(@root, 'test/support/class_times.json')))
end
