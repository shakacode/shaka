# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'shaka/install/command'

# The scheduler is a stand-in, so these tests only record the commands launchd or systemd would get.
class InstallScheduleTest < Minitest::Test
  include InstallScheduleSupport

  LAUNCH_AGENTS = 'Library/LaunchAgents'
  UNITS = '.config/systemd/user'

  def test_launchd_job_runs_the_installed_helper_when_idle_with_the_current_path
    out, = capture_io { schedule('darwin').apply('daily') }
    plist = File.read(File.join(@home, LAUNCH_AGENTS, 'com.shakacode.shaka-update.plist'))

    assert_includes out, 'Scheduled a daily Shaka update'
    [installed_helper, 'install', '--update', '--if-idle', '--directory', @install].each do |word|
      assert_includes plist, "<string>#{word.gsub('&', '&amp;')}</string>"
    end
    assert_includes plist, '<key>PATH</key><string>/opt/bin:/usr/bin</string>'
    assert_equal(%w[print bootstrap], @calls.map { |command| command[1] })
  end

  def test_launchd_off_removes_only_its_own_job
    capture_io { schedule('darwin').apply('daily') }
    File.write(File.join(@home, LAUNCH_AGENTS, 'com.shakacode.update-check.plist'), 'mine')

    assert_includes capture_io { schedule('darwin').apply('off') }.first, 'Turned off the scheduled Shaka update'
    assert_equal ['com.shakacode.update-check.plist'], Dir.children(File.join(@home, LAUNCH_AGENTS))
    refute @loaded
  end

  def test_off_without_a_job_changes_nothing
    assert_includes capture_io { schedule('darwin').apply('off') }.first, 'No scheduled Shaka update'
    assert_equal(%w[print], @calls.map { |command| command[1] })
  end

  def test_systemd_units_quote_paths_with_spaces
    capture_io { schedule('linux').apply('daily') }
    service = File.read(File.join(@home, UNITS, 'shaka-update.service'))

    assert_includes service,
                    %(ExecStart="#{installed_helper}" "install" "--update" "--if-idle" "--directory" "#{@install}"\n)
    assert_includes service, 'Environment="PATH=/opt/bin:/usr/bin"'
    assert_includes File.read(File.join(@home, UNITS, 'shaka-update.timer')), 'OnCalendar=*-*-* 04:00:00'
  end

  def test_systemd_on_and_off_enable_then_remove_both_units
    capture_io { schedule('linux').apply('daily') }
    assert @loaded
    capture_io { schedule('linux').apply('off') }

    assert_empty Dir.children(File.join(@home, UNITS))
    assert_equal(%w[show disable show daemon-reload], @calls.last(4).map { |command| command[2] })
  end

  # A timer disabled by hand can still be active, so off stops it rather than reporting nothing to do.
  def test_systemd_off_stops_an_active_timer_that_is_no_longer_enabled
    capture_io { schedule('linux').apply('daily') }
    timer = File.join(@home, UNITS, 'shaka-update.timer')
    states = ["ActiveState=active\nUnitFileState=disabled\nFragmentPath=#{timer}\n", "ActiveState=inactive\n"]
    runner = ->(command) { command[2] == 'show' ? [states.shift, true] : ((@calls << command) && ['', true]) }

    capture_io { schedule('linux', runner:).apply('off') }
    assert_includes @calls.map { |command| command[2] }, 'disable'
  end

  def test_relative_paths_are_saved_absolute_and_systemd_follows_xdg_config_home
    config = File.join(@directory, 'config')
    env = { 'SHAKA_CALL_LOG' => 'logs/calls.jsonl', 'PATH' => 'bin:/usr/bin', 'XDG_CONFIG_HOME' => config }
    capture_io { schedule('linux', env:).apply('daily') }
    service = File.read(File.join(config, 'systemd/user/shaka-update.service'))

    assert_includes service, %(Environment="SHAKA_CALL_LOG=#{File.expand_path('logs/calls.jsonl')}")
    assert_includes service, %(Environment="PATH=#{File.expand_path('bin')}:/usr/bin")
  end

  def test_without_directory_the_registered_checkout_running_the_helper_is_scheduled
    command = Shaka::Install::Command.new(@install)
    command.send(:parser).parse!(%w[--schedule daily])
    other = Shaka::Install::Command.new(@directory)
    other.send(:parser).parse!(%w[--schedule off])

    assert_equal @install, command.send(:schedule_directory)
    assert_equal File.join(Dir.home, '.local/share/shaka/source'), other.send(:schedule_directory)
  end
end
