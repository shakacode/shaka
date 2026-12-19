# frozen_string_literal: true

require 'shellwords'
require 'shaka/executable_file'
require_relative 'official_install_support'

# On Windows `install --repair` runs its steps with no shell, which a PowerShell user's PATH lacks. A
# stand-in `sh` first on PATH records a call and fails it, and the product check's PATH has no sh at all.
# Elsewhere repair runs its steps through sh, so these run only on Windows.
class InstallRepairWithoutShellTest < Minitest::Test
  include OfficialInstallSupport

  def setup
    super
    skip 'Off Windows, repair runs its steps through sh' unless Shaka::ExecutableFile.windows?
    @shim = File.join(@directory, 'shim')
    FileUtils.mkdir_p(@shim)
    File.write(File.join(@shim, 'sh'), "#!/bin/sh\necho called > #{Shellwords.escape(called)}\nexit 97\n")
    File.chmod(0o755, File.join(@shim, 'sh'))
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

  private

  def install_for_codex = installed('--directory', @root, '--repository', @remote, '--agent', 'codex')

  def repaired(environment = {})
    installed('--repair', environment:).tap { refute_path_exists called, 'repair ran sh' }
  end

  def installed(*, environment: {})
    invoke(*, environment:).tap { |output, status| assert_predicate status, :success?, output }.first
  end

  def invoke(*, environment: {})
    path = [@shim, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
    Open3.capture2e({ 'HOME' => @home, 'PATH' => path, **environment }, RbConfig.ruby, @installer, *)
  end

  def called = File.join(@directory, 'sh-called')
  def skill_link = File.join(@home, '.agents/skills/shaka')
end
