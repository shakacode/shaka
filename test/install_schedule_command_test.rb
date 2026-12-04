# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'open3'
require 'time'
require 'shaka/install/schedule'

# Runs the helper in a child process with HOME in a temporary folder and stand-in launchctl and systemctl
# first on PATH, so the real scheduler and the real installation stay untouched.
class InstallScheduleCommandTest < Minitest::Test
  include InstallScheduleSupport

  HELPER = File.expand_path('../skills/shaka/scripts/shaka', __dir__)

  def test_a_scheduled_update_skips_after_recent_use
    write_calls([{ 'command' => 'pr', 'at' => Time.now.utc.iso8601 }])
    output, status = helper('install', '--update', '--if-idle', '--directory', File.join(@directory, 'absent'))

    assert_predicate status, :success?, output
    assert_includes output, 'Skipped the update: Shaka ran at'
  end

  def test_a_scheduled_update_proceeds_after_a_quiet_hour
    write_calls([{ 'command' => 'pr', 'at' => (Time.now.utc - 7200).iso8601 }])
    output, = helper('install', '--update', '--if-idle', '--directory', File.join(@directory, 'absent'))

    refute_includes output, 'Skipped the update'
    assert_includes output, 'No Shaka installation is registered'
  end

  def test_mixed_flags_are_refused
    assert_includes helper('install', '--if-idle').first, '--if-idle requires --update'
    assert_includes helper('install', '--schedule', 'daily', '--agent', 'claude').first,
                    'Use --schedule alone or with --directory'
  end

  def test_schedule_on_and_off_drive_only_the_stand_in_scheduler
    skip 'install --schedule supports macOS and Linux' unless Shaka::Install::Schedule.platform

    %w[daily off].each do |choice|
      output, status = helper('install', '--schedule', choice, '--directory', @install)
      assert_predicate status, :success?, output
    end
    assert_match(/bootstrap|enable --now/, File.read(File.join(@directory, 'scheduler.log')))
  end

  private

  def helper(*)
    bin = File.join(@directory, 'bin')
    FileUtils.mkdir_p(bin)
    %w[launchctl systemctl].each do |name|
      File.write(File.join(bin, name), "#!/bin/sh\necho \"$*\" >> '#{File.join(@directory, 'scheduler.log')}'\n",
                 perm: 0o755)
    end
    Open3.capture2e({ 'HOME' => @home, 'SHAKA_CALL_LOG' => @log, 'PATH' => "#{bin}:#{ENV.fetch('PATH')}" }, HELPER, *)
  end
end
