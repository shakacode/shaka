# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/in_process_cli'
require 'fileutils'
require 'json'

class InProcessCliTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir('in-process-cli')
  end

  def teardown = FileUtils.remove_entry(@directory)

  def test_preserves_env_argv_io_and_git_memo_state
    before_argv = ARGV.dup
    Shaka::Configuration::GitMemo.disable

    output, error, status = InProcessCli.run('prefix', '--help', env: { 'SHAKA_TEST_PROBE' => 'inside' })

    assert_predicate status, :success?, error
    assert_includes output, 'Usage: shaka prefix'
    assert_equal before_argv, ARGV
    assert_nil ENV.fetch('SHAKA_TEST_PROBE', nil)
    assert_nil Shaka::Configuration::GitMemo.instance_variable_get(:@entries)
  end

  def test_fake_gh_maps_abort_and_honors_chdir_and_stdin
    write_fake_gh("#!/usr/bin/env ruby\nabort \"bad:\#{Dir.pwd}:\#{STDIN.read}\" if ARGV.include?('--fail')\n" \
                  "puts \"\#{Dir.pwd}|\#{STDIN.read}|\#{ARGV.join(',')}\"\n")
    sub = File.join(@directory, 'sub').tap { FileUtils.mkdir_p(it) }
    InProcessCli::FakeGh.intercept do
      out, err, ok = Open3.capture3({ 'PATH' => @directory }, 'gh', 'api', 'x', stdin_data: 'body', chdir: sub)
      assert_equal [true, "#{File.realpath(sub)}|body|api,x\n"], [ok.success?, out], err
      _, fail_err, failed = Open3.capture3({ 'PATH' => @directory }, 'gh', '--fail', stdin_data: 'in', chdir: sub)
      assert_equal 1, failed.exitstatus
      assert_includes fail_err, "bad:#{File.realpath(sub)}:in"
    end
  end

  def test_non_executable_or_shell_gh_falls_through
    non_exec = File.join(@directory, 'gh')
    File.write(non_exec, "#!/usr/bin/env ruby\nputs 'nope'\n")
    File.chmod(0o644, non_exec)
    assert_nil InProcessCli::FakeGh.resolve_path(non_exec, nil)

    shell = File.join(@directory, 'gh')
    File.write(shell, "#!/bin/sh\necho ok\n")
    File.chmod(0o755, shell)
    assert_nil InProcessCli::FakeGh.ruby_source(shell)
  end

  def test_enabled_call_log_uses_real_subprocess_and_writes_before_return
    log = File.join(@directory, 'calls.jsonl')
    output, error, status = InProcessCli.run('prefix', '--help', env: { 'SHAKA_CALL_LOG' => log })

    assert_predicate status, :success?, error
    assert_includes output, 'Usage: shaka prefix'
    assert_path_exists log
    assert_equal 'prefix', JSON.parse(File.readlines(log).last).fetch('command')
  end

  private

  def write_fake_gh(source)
    path = File.join(@directory, 'gh')
    File.write(path, source)
    File.chmod(0o755, path)
    path
  end
end
