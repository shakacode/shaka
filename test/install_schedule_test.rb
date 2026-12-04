# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'time'
require 'shaka/install/idle'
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
    quoted = %("#{@install.gsub('%', '%%').gsub('\\', '\\\\\\\\').gsub('"', '\\"')}")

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

  def test_refuses_a_missing_install_an_unknown_choice_and_other_platforms
    assert_match(/No Shaka installation/, refusal { schedule('darwin', directory: @directory).apply('daily') })
    assert_match(/daily or off/, refusal { schedule('darwin').apply('weekly') })
    assert_match(/Task Scheduler/, refusal { schedule(nil) })
  end

  def test_a_failed_scheduler_command_reports_its_output
    failing = ->(command) { command[1] == 'bootstrap' ? ['Bootstrap failed: 5', false] : ['', true] }
    assert_includes refusal { schedule('darwin', runner: failing).apply('daily') }, 'Bootstrap failed: 5'
  end

  def test_idle_reads_the_latest_call_end_and_ignores_installer_records_and_noise
    now = Time.utc(2026, 12, 1, 12)
    write_calls(['not json', { 'command' => 'install', 'at' => (now - 60).iso8601 },
                 { 'command' => 'review run', 'at' => (now - 7200).iso8601, 'duration_ms' => 3_660_000 }])

    assert_equal now - 3540, recent_call(now)
    assert_nil recent_call(now + 120)
  end

  def test_idle_treats_a_missing_or_disabled_call_log_as_quiet
    [File.join(@directory, 'none'), 'off'].each do |path|
      assert_nil Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => path })
    end
  end

  private

  def env = { 'SHAKA_CALL_LOG' => @log, 'PATH' => '/opt/bin:/usr/bin' }
  def recent_call(now) = Shaka::Install::Idle.recent_call(env:, now:)
  def refusal(&) = assert_raises(ArgumentError, &).message

  def schedule(platform, directory: @install, runner: nil)
    @calls ||= []
    runner ||= lambda { |command|
      @calls << command
      ['', true]
    }
    Shaka::Install::Schedule.new(directory:, home: @home, platform:, env:, runner:)
  end
end
