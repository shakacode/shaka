# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/script_command'
require 'bundler'

class AgentCommandsTest < Minitest::Test
  TEST_COMMAND = File.expand_path('../.agents/shaka/bin/test', __dir__)

  def test_focused_tests_override_an_inherited_bundle
    environment = { 'BUNDLE_GEMFILE' => '/missing/shaka/Gemfile', 'RUBYOPT' => '-rbundler/setup' }
    output, status = Bundler.with_unbundled_env do
      Open3.capture2e(environment, *script_command(TEST_COMMAND), 'test/recommendation_test.rb')
    end

    assert_predicate status, :success?, output
  end

  def test_focused_tests_select_the_repository_bundle_from_an_outside_directory
    Dir.mktmpdir('shaka-outside-bundle') do |outside_root|
      File.write(File.join(outside_root, 'Gemfile'), "gem 'missing-outside-bundle-gem'\n")

      output, status = Bundler.with_unbundled_env do
        Open3.capture2e(*script_command(TEST_COMMAND), 'test/recommendation_test.rb', chdir: outside_root)
      end

      assert_predicate status, :success?, output
    end
  end

  # A lone -- also names no test, and running none would report a pass.
  def test_no_test_paths_run_the_whole_suite_through_the_parallel_runner
    [[], ['--']].each do |arguments|
      output, status = run_in_stub_checkout(*arguments)

      assert_predicate status, :success?, output
      assert_equal "parallel runner []\n", output
    end
  end

  def test_the_parallel_runner_decides_the_exit_status
    output, status = run_in_stub_checkout(runner: 'exit 3')

    assert_equal 3, status.exitstatus, output
  end

  def test_focused_tests_run_directly
    [%w[test/one_test.rb], %w[-- test/one_test.rb]].each do |arguments|
      output, status = run_in_stub_checkout(*arguments)

      assert_predicate status, :success?, output
      assert_equal "one_test\n", output
    end
  end

  private

  # A checkout whose runner and test only say that they ran.
  def run_in_stub_checkout(*, runner: 'puts "parallel runner " + ARGV.inspect')
    Dir.mktmpdir('shaka-test-command') do |root|
      files = { 'Gemfile' => '', 'bin/run-tests' => runner, 'test/one_test.rb' => 'puts "one_test"',
                '.agents/shaka/bin/test' => File.read(TEST_COMMAND) }
      files.each { |path, text| write(File.join(root, path), text) }
      system('git', 'init', '-q', root, exception: true)
      command = script_command(File.join(root, '.agents/shaka/bin/test'))
      Bundler.with_unbundled_env { Open3.capture2e(*command, *) }
    end
  end

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    File.chmod(0o755, path)
  end
end
