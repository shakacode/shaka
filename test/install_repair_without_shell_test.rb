# frozen_string_literal: true

require_relative 'official_install_support'
require 'shaka/install/release_checkout'

# On Windows `install --repair` runs its steps with no shell; the hosted product check strips Unix tools
# from PATH and fails if sh.exe remains. Elsewhere repair runs through sh, so these run only on Windows.
class InstallRepairWithoutShellTest < Minitest::Test
  include OfficialInstallSupport

  # Only the standalone Windows exercise opts in. Each case has its own checkout and home.
  parallelize_me! if ENV['SHAKA_PARALLEL_INSTALL_TESTS'] == '1' && $PROGRAM_NAME == __FILE__

  def setup
    super
    skip 'Off Windows, repair runs its steps through sh' unless Shaka::ExecutableFile.windows?
  end

  def test_a_missing_link_comes_back_through_the_installer
    install_for_codex
    File.unlink(skill_link)
    assert_includes repaired, 'Repairing B9'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_link_to_nothing_points_at_its_owner_again
    install_for_codex
    File.unlink(skill_link)
    File.symlink(File.join(@directory, 'gone/skills/shaka'), skill_link)
    assert_includes repaired, 'ln -sfn'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  # Windows reads git_dir as GIT_DIR. Status and repair ignore it, so it neither hides the missing link
  # behind a refused checkout nor sends repair to another repository.
  def test_a_lowercase_git_variable_changes_nothing_status_and_repair_read
    install_for_codex
    File.unlink(skill_link)
    assert_includes repaired('git_dir' => File.join(@directory, 'absent')), 'Repairing B9'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_removed_ruby_is_recorded_with_the_ruby_running_repair
    install_for_codex
    record = File.join(@root, '.git/shaka-ruby')
    File.unlink(record)
    assert_includes installed('--status'), 'with the Ruby 3.4 or later you want recorded'
    assert_includes repaired, 'Repairing B8'
    assert_equal File.realpath(RbConfig.ruby), File.read(record).strip
  end

  # Pull repair stages and fast-forward merges cleanly on Windows even when the registered checkout
  # lacks local core.autocrlf=false and the user's HOME sets core.autocrlf=true.
  def test_pull_repair_keeps_stored_line_endings_under_home_autocrlf
    install_for_codex
    File.binwrite(File.join(@source, 'SKILL.md'), "pulled line\n")
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
    push_remote_commit("merged line\n")
    enable_home_autocrlf
    assert_includes repaired('USERPROFILE' => @home), 'Repairing B1'
    assert_equal "merged line\n", File.binread(File.join(skill_link, 'SKILL.md'))
  end

  private

  def enable_home_autocrlf
    File.write(File.join(@home, '.gitconfig'), "[core]\n\tautocrlf = true\n")
    env = { 'HOME' => @home, 'USERPROFILE' => @home }
    assert_equal 'true', Open3.capture2(env, 'git', '-C', @root, 'config', '--get', 'core.autocrlf').first.strip
  end

  def push_remote_commit(content)
    clone = File.join(@directory, 'other')
    git('clone', '-q', *Shaka::Install::ReleaseCheckout.clone_config, @remote, clone)
    File.binwrite(File.join(clone, 'skills/shaka/SKILL.md'), content)
    git('-C', clone, 'add', '.')
    git('-C', clone, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'remote')
    git('-C', clone, 'push', '-q', 'origin', 'main')
  end

  def install_for_codex = installed('--directory', @root, '--repository', @remote, '--agent', 'codex')

  def repaired(environment = {}) = installed('--repair', environment:)

  def installed(*, environment: {})
    invoke(*, environment:).tap { |output, status| assert_predicate status, :success?, output }.first
  end

  def invoke(*, environment: {})
    Open3.capture2e({ 'HOME' => @home, **environment }, RbConfig.ruby, @installer, *)
  end

  def skill_link = File.join(@home, '.agents/skills/shaka')
end
