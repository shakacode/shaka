# frozen_string_literal: true

require_relative 'install_scenario_support'

module InstallStatusWorktreeSupport
  private

  # These host links model a worktree linked by hand or by an older installer.
  def worktree_links(hosts, start = 'origin/main')
    tree = File.join(@directory, 'feature-tree')
    git('-C', @root, 'worktree', 'add', '-q', '-b', 'feature-tree', tree, *start)
    hosts.each do |directory, names|
      FileUtils.mkdir_p(File.join(@home, directory))
      names.each { |name| File.symlink(File.join(tree, 'skills', name), File.join(@home, directory, name)) }
    end
  end

  def add_claude_towers
    %w[mct-claude rct-claude].each { |name| FileUtils.cp_r(@rct_source, File.join(@root, 'skills', name)) }
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end
end

# A source checkout that is a linked worktree is unsupported: status names one command that replaces it.
class InstallStatusUnsupportedTest < Minitest::Test
  include InstallScenarioSupport
  include InstallScenarioShell
  include InstallStatusWorktreeSupport

  # The reinstall step must work: afterward the hosts use a fresh checkout with the same towers.
  def test_the_reinstall_step_replaces_a_worktree_install
    add_claude_towers
    worktree_links('.claude/skills' => %w[shaka mct-claude rct-claude])
    run_step(status(@root), 'C3')
    assert_equal 'A5', status(default_path)['state']
    assert_equal File.join(File.realpath(default_path), 'skills/rct-claude'),
                 File.realpath(File.join(@home, '.claude/skills/rct-claude'))
  end

  def test_codex_tower_worktree_reports_a_decision_without_removing_links
    worktree_links('.agents/skills' => %w[shaka rct])
    links = %w[shaka rct].map { |name| File.join(@home, '.agents/skills', name) }
    before = resolved(links)
    report = status(@root)
    assert_equal ['C3', nil], report.values_at('state', 'next_command')
    assert_includes report.fetch('decision'), '#repair-a-broken-installation'
    assert_equal before, resolved(links)
  end

  # After a failed install puts the old links back, the rerun the detail names finishes the reinstall.
  def test_the_named_rerun_finishes_a_failed_reinstall
    worktree_links('.claude/skills' => %w[shaka])
    report = status(@root)
    refute with_host_mode(0o775) { succeeds?(report['next_command']) }
    assert succeeds?(report['detail'].split('then rerun everything after the clone: ', 2).last)
    assert_equal 'A5', status(default_path)['state']
  end

  # The links go before the install runs, so a failed install puts them back.
  def test_a_failed_reinstall_restores_the_old_links
    worktree_links('.claude/skills' => %w[shaka])
    link = File.join(@home, '.claude/skills/shaka')
    before = File.realpath(link)
    report = status(@root)
    File.chmod(0o775, File.dirname(link))
    _output, process = Open3.capture2e(environment, 'sh', '-c', report['next_command'])
    refute_predicate process, :success?
    assert_equal before, File.realpath(link)
  end

  # When one old link cannot be removed, the command puts back any it did remove.
  def test_a_partial_removal_restores_the_old_links
    worktree_links('.claude/skills' => %w[shaka], '.agents/skills' => %w[shaka])
    links = [File.join(@home, '.claude/skills/shaka'), File.join(@home, '.agents/skills/shaka')]
    before = resolved(links)
    report = status(@root)
    File.chmod(0o555, File.join(@home, '.agents/skills'))
    _output, process = Open3.capture2e(environment, 'sh', '-c', report['next_command'])
    File.chmod(0o755, File.join(@home, '.agents/skills'))
    refute_predicate process, :success?
    assert_equal(before, links.map { |link| File.realpath(link) })
  end

  # One command would give every host the union of their towers, so differing hosts get a decision.
  def test_hosts_with_different_towers_get_a_decision
    add_claude_towers
    worktree_links('.claude/skills' => %w[shaka mct-claude rct-claude], '.agents/skills' => %w[shaka])
    report = status(@root)
    assert_equal 'C3', report['state']
    assert_includes report['decision'], 'one bin/install run per host'
  end

  def test_an_existing_default_directory_gets_a_decision
    worktree_links('.claude/skills' => %w[shaka])
    FileUtils.mkdir_p(File.join(default_path, 'leftover'))
    assert_equal ['C3', nil], status(@root).values_at('state', 'next_command')
  end

  def test_a_worktree_origin_token_is_never_printed
    git('-C', @root, 'remote', 'set-url', 'origin', 'https://someone:secret-token@example.com/shaka.git')
    worktree_links('.claude/skills' => %w[shaka])
    output, process = run_status(@root, '--json')
    assert_predicate process, :success?, output
    assert_equal ['C3', nil], JSON.parse(output).values_at('state', 'next_command')
    refute_includes output, 'secret-token'
  end

  # A --separate-git-dir clone (like a submodule) has a .git file too, but it is not a worktree.
  def test_a_separate_git_dir_clone_is_not_a_worktree
    clone = File.join(@directory, 'separate')
    git('clone', '-q', '--separate-git-dir', File.join(@directory, 'separate.git'), @remote, clone)
    FileUtils.mkdir_p(File.join(@home, '.claude/skills'))
    File.symlink(File.join(clone, 'skills/shaka'), File.join(@home, '.claude/skills/shaka'))
    refute_equal 'C3', status(@root)['state']
  end

  # A worktree on another branch may be a feature branch that goes away, so it gets a decision.
  def test_a_worktree_on_another_branch_gets_a_decision
    git('-C', @root, 'push', '-q', 'origin', 'main:stable')
    git('-C', @root, 'fetch', '-q', 'origin')
    worktree_links({ '.claude/skills' => %w[shaka] }, 'origin/stable')
    assert_equal ['C3', nil], status(@root).values_at('state', 'next_command')
  end

  # The clone names main, so a remote whose default branch is another still gives a main checkout.
  def test_the_reinstall_clones_main_when_the_remote_default_differs
    git('-C', @root, 'push', '-q', 'origin', 'main:stable')
    git('-C', @remote, 'symbolic-ref', 'HEAD', 'refs/heads/stable')
    worktree_links('.claude/skills' => %w[shaka])
    run_step(status(@root), 'C3')
    assert_equal 'main', git('-C', default_path, 'branch', '--show-current').strip
  end

  def test_a_worktree_that_tracks_nothing_gets_a_decision
    worktree_links({ '.claude/skills' => %w[shaka] }, nil)
    assert_equal ['C3', nil], status(@root).values_at('state', 'next_command')
  end

  private

  def run_step(report, state)
    assert_equal state, report['state']
    output, process = Open3.capture2e(environment, 'sh', '-c', report['next_command'])
    assert_predicate process, :success?, output
  end

  def resolved(links) = links.map { |link| File.realpath(link) }
end
