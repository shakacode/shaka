# frozen_string_literal: true

require_relative 'test_helper'
require 'tmpdir'
require_relative '../.github/windows/suite'

# The nightly Windows suite fails only when a file that is not already known to fail there does.
class WindowsSuiteTest < Minitest::Test
  # Runs each file with plain Ruby, because the fixture has no Gemfile.
  class PlainSuite < WindowsSuite
    def suite_child_env = {}
    def suite_file_command(file) = [RbConfig.ruby, '--disable-gems', file]
  end

  def test_known_failures_alone_pass
    output, suite = run_suite({ 'good' => 'exit 0', 'old' => 'exit 1' }, known: ['old'])

    assert_predicate suite, :ok?, output
    assert_includes output, 'suite failed files=1 known=1 new=0'
    refute_includes output, 'LISTED FILE PASSED'
  end

  def test_a_new_failure_fails_the_suite_and_is_named
    output, suite = run_suite({ 'fresh' => 'exit 1', 'old' => 'exit 1' }, known: ['old'])

    refute_predicate suite, :ok?
    assert_includes output, 'NEW WINDOWS FAILURE test/fresh_test.rb'
    refute_includes output, 'NEW WINDOWS FAILURE test/old_test.rb'
  end

  def test_a_listed_file_that_passes_is_named
    output, suite = run_suite({ 'old' => 'exit 0' }, known: ['old'])

    assert_predicate suite, :ok?, output
    assert_includes output, 'LISTED FILE PASSED test/old_test.rb'
  end

  def test_shards_together_run_every_file_once
    tests = %w[a b c d e].to_h { |name| [name, 'exit 0'] }
    ran = (1..3).map { |index| run_shard("#{index}/3", tests).scan(/^PASS (\S+)$/).flatten }

    assert_equal [2, 2, 1], ran.map(&:size)
    assert_equal tests.keys.map { |name| "test/#{name}_test.rb" }, ran.flatten.sort
  end

  # This file runs in one of the nightly shards and starts suites of its own.
  def test_test_files_do_not_inherit_the_shard
    run_shard('1/1', { 'a' => "exit(ENV.key?('SHAKA_SUITE_SHARD') ? 1 : 0)" })
  end

  # Another shard runs the listed file, so this one cannot say whether it passed.
  def test_a_shard_reports_only_its_own_listed_files
    output = run_shard('1/2', { 'a' => 'exit 0', 'b' => 'exit 1' }, known: %w[a b])

    assert_includes output, 'LISTED FILE PASSED test/a_test.rb'
    refute_includes output, 'test/b_test.rb'
  end

  # Without Git nothing is tested, so a listed file must not excuse it.
  def test_a_missing_git_fails_the_suite_even_from_a_listed_file
    output, suite = run_suite({ 'old' => "abort 'git executable not found'" }, known: ['old'])

    refute_predicate suite, :ok?
    assert_includes output, 'git executable not found; pull request 748'
    refute_includes output, 'LISTED FILE PASSED'
  end

  def test_a_file_that_never_exits_counts_as_a_failure
    with_suite({ 'slow' => 'sleep 60', 'good' => 'exit 0' }, known: []) do |suite|
      failed = nil
      capture_io { failed = WindowsSuitePool.new(suite, workers: 2, seconds: 2).run(files(suite)) }
      assert_equal ['test/slow_test.rb'], failed
    end
  end

  # A stale name would exempt a later file that reuses it.
  def test_the_repository_list_is_sorted_and_names_files_that_exist
    root = File.expand_path('..', __dir__)
    listed = WindowsSuite.new(root).send(:known_failures)

    refute_empty listed
    assert_equal listed.uniq.sort, listed
    assert_empty(listed.reject { |file| File.file?(File.join(root, file)) })
  end

  private

  def run_shard(shard, tests, known: [])
    previous = ENV.fetch('SHAKA_SUITE_SHARD', nil)
    ENV['SHAKA_SUITE_SHARD'] = shard
    output, suite = run_suite(tests, known:)
    assert_predicate suite, :ok?, output
    output
  ensure
    ENV['SHAKA_SUITE_SHARD'] = previous
  end

  def run_suite(tests, known:)
    with_suite(tests, known:) do |suite|
      output, = capture_io { suite.call }
      return [output, suite]
    end
  end

  def with_suite(tests, known:)
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p([File.join(root, 'test'), File.join(root, '.github/windows')])
      tests.each { |name, body| File.write(File.join(root, "test/#{name}_test.rb"), "#{body}\n") }
      list = known.map { |name| "test/#{name}_test.rb\n" }
      File.write(File.join(root, WindowsSuite::KNOWN_FAILURES), "# Known.\n\n#{list.join}")
      yield PlainSuite.new(root)
    end
  end

  def files(suite) = Dir.glob('test/*_test.rb', base: suite.root)
end
