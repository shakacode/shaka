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

  # A run that hits the time limit during the second pass must still say what broke.
  def test_new_failures_are_named_before_they_run_again
    output, = run_suite({ 'fresh' => 'exit 1', 'other' => 'exit 1' }, known: [])
    before, after = output.split("RUNNING AGAIN test/fresh_test.rb test/other_test.rb\n")

    assert_includes before, 'FAIL test/other_test.rb'
    assert_includes after, 'FAIL test/fresh_test.rb'
  end

  def test_a_listed_file_that_passes_is_named
    output, suite = run_suite({ 'old' => 'exit 0' }, known: ['old'])

    assert_predicate suite, :ok?, output
    assert_includes output, 'LISTED FILE PASSED test/old_test.rb'
  end

  # Some files fail on Windows only now and then, so one failure is not evidence of a break.
  def test_an_unlisted_file_that_passes_on_its_second_run_does_not_fail_the_suite
    flaky = "ran = File.exist?('ran')\nFile.write('ran', '')\nexit ran"
    output, suite = run_suite({ 'flaky' => flaky }, known: [])

    assert_predicate suite, :ok?, output
    assert_includes output, 'suite failed files=1 known=0 new=0'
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
