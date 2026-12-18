# frozen_string_literal: true

require 'shellwords'
require_relative 'official_install_support'

# `install --repair` runs its steps with no shell, which a PowerShell user's PATH lacks. A stand-in `sh`
# first on PATH records a call and fails it. On Windows the product check's PATH has no sh at all.
class InstallRepairWithoutShellTest < Minitest::Test
  include OfficialInstallSupport

  def setup
    super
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

  private

  def install_for_codex = installed('--directory', @root, '--repository', @remote, '--agent', 'codex')

  def repaired
    installed('--repair').tap { refute_path_exists called, 'repair ran sh' }
  end

  def installed(*) = invoke(*).tap { |output, status| assert_predicate status, :success?, output }.first

  def invoke(*)
    path = [@shim, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
    Open3.capture2e({ 'HOME' => @home, 'PATH' => path }, RbConfig.ruby, @installer, *)
  end

  def called = File.join(@directory, 'sh-called')
  def skill_link = File.join(@home, '.agents/skills/shaka')
end
