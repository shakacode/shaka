# frozen_string_literal: true

require_relative 'official_install_support'
require 'shaka/install/session_hook'

# Verifies Antigravity installation, shared ~/.agents/skills links, and ~/.gemini/config/hooks.json management.
class AntigravityInstallTest < Minitest::Test
  include OfficialInstallSupport

  UNRELATED = {
    'orca-status' => {
      'PreInvocation' => [{ 'type' => 'command', 'command' => 'mine', 'timeout' => 10 }],
      'PostToolUse' => [{ 'matcher' => '*', 'hooks' => [{ 'type' => 'command', 'command' => 'tool' }] }]
    }
  }.freeze

  def test_install_shares_agents_skills_with_codex_without_duplicates_and_updates
    install_antigravity('--agent', 'codex')
    assert_shared_install
    assert_equal 1, installed('--status').scan('  link ').size
    publish_updated_skill
    assert_includes installed('--update'), 'Verified Shaka installation'
    assert_equal 'updated skill', File.read(File.join(skill_link, 'SKILL.md'))
    assert_equal [helper_command], shaka_commands
  end

  def test_verify_detects_missing_link_and_repair_restores_it
    install_antigravity
    File.unlink(skill_link)
    refute_predicate invoke('--verify').last, :success?
    assert_includes installed('--repair'), 'Verified Shaka installation'
    assert_equal File.realpath(@source), File.readlink(skill_link)
  end

  def test_install_preserves_other_hook_groups_and_opt_out_removes_only_shaka
    write_hooks(UNRELATED)
    assert_includes installed('--repository', @remote, '--agent', 'antigravity'),
                    'Set the Antigravity update-check hook'
    assert_equal UNRELATED, hooks.except('shaka-update-check')
    assert_equal [{ 'type' => 'command', 'command' => helper_command }], hooks.dig('shaka-update-check', 'SessionStart')
    assert_includes installed('--agent', 'antigravity', '--no-session-hook'),
                    'Removed the Antigravity update-check hook'
    assert_equal UNRELATED, hooks
  end

  def test_unreadable_hooks_skip_by_default_and_stop_explicit_session_hook
    write_hooks('{ not json')
    output = refused('--repository', @remote, '--agent', 'antigravity', '--session-hook')
    assert_includes output, 'Antigravity hooks are not valid JSON'
    assert_includes output, 'rerun bin/install without --session-hook'
    refute_path_exists skill_link
    assert_includes installed('--repository', @remote, '--agent', 'antigravity'),
                    'Skipped the Antigravity update-check hook'
    assert_equal '{ not json', File.read(hooks_path)
  end

  def test_combined_claude_and_antigravity_manage_both_hooks
    output = installed('--repository', @remote, '--agent', 'claude', '--agent', 'antigravity')
    assert_includes output, 'Set the Claude Code update-check hook'
    assert_includes output, 'Set the Antigravity update-check hook'
    removal = installed('--agent', 'claude', '--agent', 'antigravity', '--no-session-hook')
    assert_includes removal, 'Removed the Claude Code update-check hook'
    assert_includes removal, 'Removed the Antigravity update-check hook'
    assert_empty hooks
  end

  def test_symlinked_hooks_file_stays_a_symlink_and_reinstall_replaces_old_hook
    link_hooks_file
    hook('/old/skills/shaka/scripts/shaka').apply(true)
    hook('/new place/skills/shaka/scripts/shaka').apply(true)
    assert File.symlink?(hooks_path)
    assert_equal ['/new\\ place/skills/shaka/scripts/shaka update-check --session-start --format antigravity'],
                 shaka_commands
  end

  private

  def link_hooks_file
    real = File.join(@directory, 'dotfiles', 'hooks.json')
    FileUtils.mkdir_p([File.dirname(real), File.dirname(hooks_path)])
    File.write(real, JSON.generate(UNRELATED))
    File.symlink(real, hooks_path)
  end

  def assert_shared_install
    assert_equal File.realpath(@source), File.readlink(skill_link)
    assert_equal 1, recorded_targets.size
    assert_equal [helper_command], shaka_commands
  end

  def hook(path) = Shaka::Install::SessionHook.new(path, home: @home, agent: 'antigravity')
  def skill_link = File.join(@home, '.agents/skills/shaka')
  def hooks_path = File.join(@home, '.gemini/config/hooks.json')
  def hooks = JSON.parse(File.read(hooks_path))
  def recorded_targets = JSON.parse(File.read(File.join(@root, '.git/shaka-install.json'))).fetch('targets')

  def helper_command
    "#{File.join(@home, '.agents/skills/shaka/scripts/shaka')} update-check --session-start --format antigravity"
  end

  def shaka_commands
    (hooks.dig('shaka-update-check', 'SessionStart') || []).select { Shaka::Install::SessionHook.owned?(it) }
                                                           .map { it['command'] }
  end

  def write_hooks(value)
    FileUtils.mkdir_p(File.dirname(hooks_path))
    File.write(hooks_path, value.is_a?(String) ? value : JSON.generate(value))
  end

  def install_antigravity(*extra)
    installed('--directory', @root, '--repository', @remote, '--agent', 'antigravity', *extra)
  end

  def publish_updated_skill
    File.write(File.join(@source, 'SKILL.md'), 'updated skill')
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def installed(*) = invoke(*).tap { |output, status| assert_predicate status, :success?, output }.first
  def refused(*) = invoke(*).tap { |output, status| refute_predicate status, :success?, output }.first
end
