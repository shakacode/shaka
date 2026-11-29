# frozen_string_literal: true

require 'stringio'
require_relative 'official_install_support'
require 'shaka/startup_notice'
require 'shaka/update_check/cache'

# Verifies Antigravity SessionStart JSON injectSteps formatting and explicit-hook preflight checks.
class AntigravitySessionStartTest < Minitest::Test
  include OfficialInstallSupport

  def teardown
    File.chmod(0o700, hooks_folder) if File.directory?(hooks_folder)
    super
  end

  def test_antigravity_session_start_emits_inject_steps_when_update_is_due_and_empty_json_when_current
    installed('--directory', @root, '--repository', @remote, '--agent', 'antigravity')
    root = File.realpath(@root)
    assert_injects_reminder(root)
    record_current_check(root)
    assert_equal({}, run_session_start(root))
  end

  def test_explicit_session_hook_refuses_unwritable_hooks_directory_before_modifying_links_or_claude
    skip 'Requires a user subject to directory permissions' if Process.euid.zero?
    FileUtils.mkdir_p(hooks_folder)
    File.chmod(0o500, hooks_folder)
    output, status = invoke('--repository', @remote, '--agent', 'claude', '--agent', 'antigravity', '--session-hook')
    refute_predicate status, :success?, output
    assert_includes output, 'Antigravity hooks cannot be written'
    refute_path_exists File.join(@home, '.agents/skills/shaka')
    refute_path_exists File.join(@home, '.claude/settings.json')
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

  private

  def hooks_folder = File.join(@home, '.gemini/config')

  def assert_injects_reminder(root)
    parsed = run_session_start(root)
    message = parsed.dig('injectSteps', 0, 'systemMessage', 'systemMessage')
    assert_includes message, 'Shaka update check:'
    assert_includes message, 'update-check'
  end

  def run_session_start(root)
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
