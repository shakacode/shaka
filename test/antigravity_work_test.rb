# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'rbconfig'

module AntigravityWorkFixture
  # A project Gemfile the session's own commands must still see; the fake host runs under it too.
  PROJECT_GEMFILE = File.expand_path('../Gemfile', __dir__)

  def setup
    @directory = Dir.mktmpdir('shaka-antigravity-launcher-test')
    @target = File.join(@directory, 'consumer repo')
    @capture = File.join(@directory, 'capture.json')
    FileUtils.mkdir_p([@target, File.join(@directory, 'bin'), File.join(@directory, 'temp')])
    copy_source
    _output, error, status = Open3.capture3('git', 'init', '--quiet', @target)
    assert_predicate status, :success?, error
    write_agy
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  private

  def copy_source
    @source = File.join(@directory, 'trusted source', 'shaka')
    @command = File.join(@source, 'scripts', 'shaka')
    FileUtils.mkdir_p(File.dirname(@source))
    FileUtils.cp_r(File.expand_path('../skills/shaka', __dir__), @source)
  end

  def started(*, env: {})
    _output, error, status = launch(*, env:)
    assert_predicate status, :success?, error
    JSON.parse(File.read(@capture))
  end

  def launch(*, directory: @target, command: @command, temporary: File.join(@directory, 'temp'), env: {})
    environment = { 'PATH' => "#{@directory}/bin:#{ENV.fetch('PATH')}", 'WORK_CAPTURE' => @capture,
                    'TMPDIR' => temporary, 'BUNDLE_GEMFILE' => PROJECT_GEMFILE }.merge(env)
    Open3.capture3(environment, *shaka_command(command), 'work', '--host', 'antigravity', *, chdir: directory)
  end

  def write_agy
    executable = File.join(@directory, 'bin', 'agy')
    File.write(executable, <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      File.write(ENV.fetch('WORK_CAPTURE'), JSON.generate(
        argv: ARGV, cwd: Dir.pwd, conversation_id: ENV['ANTIGRAVITY_CONVERSATION_ID'],
        shaka_ruby: ENV['SHAKA_RUBY'], bundle_gemfile: ENV['BUNDLE_GEMFILE']
      ))
    RUBY
    FileUtils.chmod(0o755, executable)
  end
end

class AntigravityWorkTest < Minitest::Test
  include AntigravityWorkFixture

  def test_starts_sandboxed_interactive_agy_in_the_target_checkout
    capture = started('Fix the failing test')
    assert_equal File.realpath(@target), capture['cwd']
    assert_equal ['--sandbox', '--prompt-interactive', capture['argv'].last], capture['argv']
    assert_includes capture['argv'].last, 'Fix the failing test'
  end

  def test_prompt_uses_absolute_trusted_skill_and_preserves_task_text_without_shell_expansion
    marker = File.join(@directory, 'injected')
    task = "Fix $(touch #{marker}); preserve \"quotes\" and\nnewlines"
    prompt = started(task)['argv'].last
    assert_includes prompt, File.realpath(File.join(@source, 'SKILL.md'))
    assert_equal task, JSON.parse(prompt.lines.last)
    refute_path_exists marker
  end

  def test_clears_parent_antigravity_conversation_id_for_an_isolated_session
    capture = started('Fix the test', env: { 'ANTIGRAVITY_CONVERSATION_ID' => '11111111-1111-4111-8111-111111111111' })
    assert_nil capture['conversation_id']
  end

  def test_prompt_does_not_forbid_changing_the_checkout_agy_runs_in
    prompt = started('Fix the test')['argv'].last
    assert_includes prompt, 'Keep the trusted workflow outside writable paths.'
    refute_includes prompt, 'Keep this host session root unchanged'
  end

  def test_session_pins_the_workflow_helper_and_launching_ruby
    capture = started('Fix the test')
    assert_equal File.realpath(RbConfig.ruby), capture['shaka_ruby']
    assert_equal PROJECT_GEMFILE, capture['bundle_gemfile'], 'project commands keep their Gemfile'
    assert_includes capture['argv'].last, JSON.generate(File.realpath(@command))
  end

  def test_help_names_antigravity_as_a_host_option
    output, error, status = Open3.capture3({ 'PATH' => "#{@directory}/bin:#{ENV.fetch('PATH')}" },
                                           *shaka_command(@command), 'work', '--help')
    assert_predicate status, :success?, error
    assert_includes output, '--host'
    assert_includes output, 'antigravity'
  end

  def test_requires_a_task_without_starting_agy
    _output, error, status = launch
    refute_predicate status, :success?
    assert_includes error, 'shaka work:'
    refute_path_exists @capture
  end

  def test_refuses_to_launch_when_the_target_contains_the_trusted_workflow
    Open3.capture3('git', 'init', '--quiet', @source)
    _output, error, status = launch('--repo', @source, 'Fix the workflow')
    refute_predicate status, :success?
    assert_includes error, 'trusted workflow'
    refute_path_exists @capture
  end

  def test_refuses_an_installed_skill_link_inside_the_writable_target
    parent = File.join(@target, 'installed skills')
    FileUtils.mkdir_p(parent)
    link = File.join(parent, 'shaka')
    File.symlink(File.realpath(@source), link)
    _output, error, status = launch('Fix the test', command: File.join(link, 'scripts', 'shaka'))
    refute_predicate status, :success?
    assert_includes error, 'trusted workflow'
    refute_path_exists @capture
  end

  def test_refuses_a_lexical_target_alias_inside_the_trusted_source
    alias_path = File.join(@source, 'consumer alias')
    File.symlink(@target, alias_path)
    _output, error, status = launch('--repo', alias_path, 'Fix the test')
    refute_predicate status, :success?
    assert_includes error, 'trusted workflow'
    refute_path_exists @capture
  end
end
