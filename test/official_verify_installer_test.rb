# frozen_string_literal: true

require_relative 'install_scenario_support'

# Verifying another checkout prints steps that run the installer doing the verifying, never the target's own.
class OfficialVerifyInstallerTest < Minitest::Test
  include InstallScenarioSupport
  include InstallRefusalSteps

  def test_a_missing_link_or_ruby_is_restored_by_the_verifying_installer
    target = registered_target
    [-> { File.unlink(File.join(@home, '.claude/skills/shaka')) },
     -> { File.write(File.join(target, '.git/shaka-ruby'), "/missing/ruby\n") }].each do |damage|
      damage.call
      step = refused(@root, '--directory', target, '--verify')
      assert_equal "#{trusted_installer} --directory #{Shellwords.escape(File.realpath(target))}", step
      run_step(step)
      installer(@root, '--directory', target, '--verify')
    end
  end

  def test_a_pull_is_recorded_by_the_verifying_installer
    target = registered_target
    pull(target)
    step = refusal(@root, '--directory', target, '--verify')[/Run (.+) to record it\./, 1]
    assert_equal "#{trusted_installer} --directory #{Shellwords.escape(File.realpath(target))} --update", step
    run_step(step)
    installer(@root, '--directory', target, '--verify')
  end

  # A managed skill copy holds only skills, so its helper is the installer it can name.
  def test_a_skill_copy_without_an_installer_names_its_helper
    target = registered_target
    helper = skill_copy_helper
    File.unlink(File.join(@home, '.claude/skills/shaka'))
    output, process = Open3.capture2e(environment, helper, 'install', '--directory', target, '--verify')
    refute_predicate process, :success?, output
    step = output[/Next: (.+?)\.?\s*\z/m, 1]
    assert_equal "#{Shellwords.escape(helper)} install --directory #{Shellwords.escape(File.realpath(target))}", step
    run_step(step)
    installer(@root, '--directory', target, '--verify')
  end

  def test_a_development_warning_prints_no_installer
    target = registered_target
    git('-C', target, 'branch', 'extra')
    assert_confirmation(installer(@root, '--directory', target, '--verify'), target)
  end

  # Following the printed words moves the confirmed installation, even when another one owns a standard host link.
  def test_an_old_settings_location_is_taken_over_without_moving_another_installation
    old_location_install('--skills-dir', @skills_dir)
    target = registered_target
    assert_confirmation(refusal(@root, '--directory', old_path, '--verify'), old_path)
    FileUtils.mkdir_p(File.join(default_path, 'in-use'))
    moved = File.join(@directory, 'moved')
    installer(@root, '--directory', moved, '--take-over', '--skills-dir', @skills_dir)
    assert_linked(moved, @destination)
    assert_linked(target, File.join(@home, '.claude/skills/shaka'))
  end

  private

  def registered_target
    clone_to(File.join(@directory, 'target')).tap do |target|
      run_install(target, '--directory', target, '--repository', @remote, '--agent', 'claude')
    end
  end

  # Runs this repository's installer the way the helper does, from a folder that has no bin/install.
  def skill_copy_helper
    copy = File.realpath(FileUtils.mkdir_p(File.join(@directory, 'copy/skills/shaka/scripts')).first)
    command = File.expand_path('../skills/shaka/lib/shaka/install/command', __dir__)
    run = "exit Shaka::Install::Command.new(#{File.dirname(copy, 3).dump}, program: 'shaka install').run(ARGV.drop(1))"
    File.join(copy, 'shaka').tap do |helper|
      File.write(helper, "#!#{RbConfig.ruby}\nrequire #{command.dump}\n#{run}\n", perm: 0o755)
    end
  end

  def assert_linked(root, link)
    assert_equal File.realpath(File.join(root, 'skills/shaka')), File.realpath(link)
  end

  def assert_confirmation(output, target)
    step = output[/Next: .*/]
    assert_includes step, 'a person must confirm that they made this Shaka installation'
    assert_includes step, "for a new folder (#{default_path} unless it is in use), --take-over, and --skills-dir"
    refute_includes step, File.realpath(target)
    refute_includes output, File.join(File.realpath(target), 'bin/install')
  end

  def trusted_installer = Shellwords.escape(File.join(@root, 'bin/install'))
end
