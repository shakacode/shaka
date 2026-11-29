# frozen_string_literal: true

require 'stringio'
require_relative 'official_install_support'
require 'shaka/startup_notice'
require 'shaka/update_check/cache'

# Verifies Antigravity SessionStart stdin auto-detection, injectSteps JSON, and hook failure boundaries.
class AntigravitySessionStartTest < Minitest::Test
  include OfficialInstallSupport

  ANTIGRAVITY_STDIN = '{"hookEventName":"SessionStart","conversationId":"abc"}'
  CLAUDE_STDIN = '{"hook_event_name":"SessionStart","session_id":"abc"}'

  def teardown
    File.chmod(0o700, hooks_folder) if File.directory?(hooks_folder)
    super
  end

  def test_session_start_auto_detects_antigravity_stdin_and_keeps_claude_plain_text
    installed('--directory', @root, '--repository', @remote, '--agent', 'antigravity')
    root = File.realpath(@root)
    assert_equal :antigravity, Shaka::UpdateCheck::Notice.detect_session_start_format(StringIO.new(ANTIGRAVITY_STDIN))
    assert_equal :text, Shaka::UpdateCheck::Notice.detect_session_start_format(StringIO.new(CLAUDE_STDIN))
    assert_injects_reminder(root)
    assert_claude_plain_text(root)
    record_current_check(root)
    assert_equal({}, run_antigravity_start(root))
  end

  def test_explicit_session_hook_refuses_unwritable_or_unsearchable_hooks_directory_before_changes
    skip 'Requires a user subject to directory permissions' if Process.euid.zero?
    [0o500, 0o600].each { |mode| assert_refused_hooks_mode(mode) }
  end

  def test_explicit_session_hook_refuses_dangling_hooks_parent_symlink_before_changes
    FileUtils.mkdir_p(File.dirname(hooks_folder))
    File.symlink(File.join(@directory, 'missing-target'), hooks_folder)
    output, status = invoke('--repository', @remote, '--agent', 'claude', '--agent', 'antigravity', '--session-hook')
    refute_predicate status, :success?, output
    assert_includes output, 'Antigravity hooks cannot be written'
    refute_path_exists File.join(@home, '.agents/skills/shaka')
    refute_path_exists File.join(@home, '.claude/settings.json')
  end

  def test_session_start_detects_antigravity_on_open_and_split_pipe_without_blocking
    reader, writer = IO.pipe
    thread = write_split_payload(writer)
    assert_equal :antigravity, Shaka::UpdateCheck::Notice.detect_session_start_format(reader)
  ensure
    thread&.join
    [reader, writer].each { it&.close }
  end

  def test_explicit_session_hook_allows_reinstall_in_readonly_directory_when_hook_already_matches
    skip 'Requires a user subject to directory permissions' if Process.euid.zero?
    installed('--directory', @root, '--repository', @remote, '--agent', 'antigravity')
    File.chmod(0o500, hooks_folder)
    assert_includes installed('--directory', @root, '--agent', 'antigravity', '--session-hook'),
                    'Verified Shaka installation'
  end

  def test_default_install_skips_and_preserves_a_dangling_hooks_json_symlink
    FileUtils.mkdir_p(hooks_folder)
    hooks_file = File.join(hooks_folder, 'hooks.json')
    File.symlink(File.join(@directory, 'missing-hooks.json'), hooks_file)
    output = installed('--repository', @remote, '--agent', 'antigravity')
    assert_includes output, 'Skipped the Antigravity update-check hook'
    assert File.symlink?(hooks_file)
    refute_path_exists hooks_file
  end

  private

  def write_split_payload(writer)
    writer.write(ANTIGRAVITY_STDIN.slice(0, 20))
    writer.flush
    Thread.new do
      sleep(0.02)
      writer.write(ANTIGRAVITY_STDIN.slice(20..))
      writer.flush
    end
  end

  def assert_refused_hooks_mode(mode)
    FileUtils.mkdir_p(hooks_folder)
    File.chmod(mode, hooks_folder)
    output, status = invoke('--repository', @remote, '--agent', 'claude', '--agent', 'antigravity', '--session-hook')
    File.chmod(0o700, hooks_folder)
    refute_predicate status, :success?, "#{mode.to_s(8)}: #{output}"
    assert_includes output, 'Antigravity hooks cannot be written'
    refute_path_exists File.join(@home, '.agents/skills/shaka')
    refute_path_exists File.join(@home, '.claude/settings.json')
  end

  def hooks_folder = File.join(@home, '.gemini/config')

  def assert_injects_reminder(root)
    message = run_antigravity_start(root).dig('injectSteps', 0, 'systemMessage', 'systemMessage')
    assert_includes message, 'Shaka update check:'
    assert_includes message, 'update-check'
  end

  def assert_claude_plain_text(root)
    output = StringIO.new
    assert_equal 0, Shaka::StartupNotice.session_start(output:, home: @home, root:, format: :text)
    assert_match(/\AShaka update check: /, output.string)
  end

  def run_antigravity_start(root)
    output = StringIO.new
    assert_equal 0, Shaka::StartupNotice.session_start(output:, home: @home, root:, format: :antigravity)
    JSON.parse(output.string)
  end

  def record_current_check(root)
    head = git('-C', root, 'rev-parse', 'HEAD').strip
    installed = { 'commit' => head, 'revision' => head, 'compared' => 'shakacode/shaka main' }
    Shaka::UpdateCheck::Cache.record(root, { 'status' => 'current', 'guidance' => 'Current.' },
                                     installed:, home: @home)
  end

  def installed(*) = invoke(*).tap { |output, status| assert_predicate status, :success?, output }.first
end
