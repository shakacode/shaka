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

  def test_a_development_warning_names_the_verifying_installer
    target = registered_target
    git('-C', target, 'branch', 'extra')
    output = installer(@root, '--directory', target, '--verify')
    step = output[/Next: (.+)$/, 1]
    assert_equal "#{trusted_installer} --directory #{Shellwords.escape(default_path)} --take-over", step
    run_step(step)
    assert_equal File.realpath(File.join(default_path, 'skills/shaka')), linked_skill
  end

  def test_an_old_settings_location_is_taken_over_by_the_verifying_installer
    old_location_install('--agent', 'claude')
    step = refused(@root, '--directory', old_path, '--verify')
    assert_equal "#{trusted_installer} --directory #{Shellwords.escape(default_path)} --take-over", step
    run_step(step)
    assert_equal File.realpath(File.join(default_path, 'skills/shaka')), linked_skill
  end

  private

  def registered_target
    clone_to(File.join(@directory, 'target')).tap do |target|
      run_install(target, '--directory', target, '--repository', @remote, '--agent', 'claude')
    end
  end

  def trusted_installer = Shellwords.escape(File.join(@root, 'bin/install'))
  def linked_skill = File.realpath(File.join(@home, '.claude/skills/shaka'))
end
