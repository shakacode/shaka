# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'shaka/install/schedule'

# The scheduler runner is injected, so these tests only record the commands launchd or systemd would get.
class InstallScheduleTest < Minitest::Test
  include InstallScheduleSupport

  LAUNCH_AGENTS = 'Library/LaunchAgents'
  UNITS = '.config/systemd/user'

  def test_launchd_job_runs_the_installed_helper_when_idle_with_the_current_path
    out, = capture_io { schedule('darwin').apply('daily') }
    plist = File.read(File.join(@home, LAUNCH_AGENTS, 'com.shakacode.shaka-update.plist'))

    assert_includes out, 'Scheduled a daily Shaka update'
    [installed_helper, 'install', '--update', '--if-idle', '--directory', @install].each do |word|
      assert_includes plist, "<string>#{word}</string>"
    end
    assert_includes plist, '<key>PATH</key><string>/opt/bin:/usr/bin</string>'
    assert_equal(%w[bootout bootstrap], @calls.map { |command| command[1] })
  end

  def test_launchd_off_removes_only_its_own_job
    capture_io { schedule('darwin').apply('daily') }
    File.write(File.join(@home, LAUNCH_AGENTS, 'com.shakacode.update-check.plist'), 'mine')

    assert_includes capture_io { schedule('darwin').apply('off') }.first, 'Turned off the scheduled Shaka update'
    assert_equal ['com.shakacode.update-check.plist'], Dir.children(File.join(@home, LAUNCH_AGENTS))
    assert_equal 'bootout', @calls.last[1]
  end

  def test_off_without_a_job_changes_nothing
    assert_includes capture_io { schedule('darwin').apply('off') }.first, 'No scheduled Shaka update'
    assert_empty @calls
  end

  def test_systemd_units_quote_special_characters_in_paths
    capture_io { schedule('linux').apply('daily') }
    service = File.read(File.join(@home, UNITS, 'shaka-update.service'))
    # The install folder is `install 100%"\$x`; systemd needs each of those four characters escaped.
    escaped = '/install 100%%\"\\\\$$x'
    quoted = %("#{@directory}#{escaped}")

    assert_includes service, %(ExecStart=#{quoted.delete_suffix('"')}/skills/shaka/scripts/shaka" "install")
    assert_includes service, %("--directory" #{quoted}\n)
    assert_includes service, 'Environment="PATH=/opt/bin:/usr/bin"'
    assert_includes File.read(File.join(@home, UNITS, 'shaka-update.timer')), 'OnCalendar=*-*-* 04:00:00'
  end

  def test_systemd_on_and_off_enable_then_remove_both_units
    capture_io { schedule('linux').apply('daily') }
    assert_equal([%w[disable --now shaka-update.timer], %w[daemon-reload], %w[enable --now shaka-update.timer]],
                 @calls.map { |command| command.drop(2) })
    @calls.clear
    capture_io { schedule('linux').apply('off') }

    assert_empty Dir.children(File.join(@home, UNITS))
    assert_equal([%w[disable --now shaka-update.timer], %w[daemon-reload]], @calls.map { |command| command.drop(2) })
  end

  def test_relative_call_log_is_saved_absolute_and_systemd_follows_xdg_config_home
    config = File.join(@directory, 'config')
    env = { 'SHAKA_CALL_LOG' => 'logs/calls.jsonl', 'XDG_CONFIG_HOME' => config }
    capture_io { schedule('linux', env:).apply('daily') }

    assert_includes File.read(File.join(config, 'systemd/user/shaka-update.service')),
                    %(Environment="SHAKA_CALL_LOG=#{File.expand_path('logs/calls.jsonl')}")
  end
end

# What --schedule refuses and how it recovers from scheduler failures.
class InstallScheduleSafetyTest < Minitest::Test
  include InstallScheduleSupport

  LAUNCH_AGENTS = 'Library/LaunchAgents'

  def test_refuses_a_missing_install_an_unknown_choice_and_other_platforms
    assert_match(/No Shaka installation/, refusal { schedule('darwin', directory: @directory).apply('daily') })
    File.write(File.join(@install, '.git', 'shaka-install.json'), '{}')
    assert_match(/Installation record does not match/, refusal { schedule('darwin').apply('daily') })
    assert_match(/daily or off/, refusal { schedule('darwin').apply('weekly') })
    assert_match(/Task Scheduler/, refusal { schedule(nil) })
  end

  def test_a_failed_scheduler_command_reports_its_output
    failing = ->(command) { command[1] == 'bootstrap' ? ['Bootstrap failed: 5', false] : ['', true] }
    assert_includes refusal { schedule('darwin', runner: failing).apply('daily') }, 'Bootstrap failed: 5'
  end

  def test_a_job_file_it_did_not_write_is_refused_and_kept
    plist = File.join(@home, LAUNCH_AGENTS, 'com.shakacode.shaka-update.plist')
    FileUtils.mkdir_p(File.dirname(plist))
    File.write(plist, 'mine')

    %w[daily off].each do |choice|
      assert_match(/not written by install --schedule/, refusal do
        schedule('darwin').apply(choice)
      end)
    end
    assert_equal 'mine', File.read(plist)
  end

  def test_off_keeps_a_job_that_stays_loaded_and_removes_one_already_unloaded
    capture_io { schedule('darwin').apply('daily') }
    assert_includes refusal { schedule('darwin', runner: runner_failing('bootout')).apply('off') }, 'bootout failed'
    assert_path_exists File.join(@home, LAUNCH_AGENTS, 'com.shakacode.shaka-update.plist')

    capture_io { schedule('darwin', runner: runner_failing('bootout', loaded: false)).apply('off') }
    assert_empty Dir.children(File.join(@home, LAUNCH_AGENTS))
  end

  def test_a_refused_bootstrap_is_retried_once
    capture_io { schedule('darwin', runner: runner_failing('bootstrap')).apply('daily') }
    assert_equal(%w[bootout bootstrap bootstrap], @calls.map { |command| command[1] })
  end
end
