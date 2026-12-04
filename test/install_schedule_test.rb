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
    assert_equal(%w[print bootout bootstrap], @calls.map { |command| command[1] })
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

  # A job whose file moved, for example after XDG_CONFIG_HOME changed, is still stopped by name.
  def test_off_stops_a_loaded_job_whose_files_are_gone
    capture_io { schedule('linux').apply('daily') }
    FileUtils.rm_r(File.join(@home, UNITS))

    assert_includes capture_io { schedule('linux').apply('off') }.first, 'Turned off the scheduled Shaka update.'
    refute @loaded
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
    assert_equal(%w[disable is-enabled daemon-reload], @calls.last(3).map { |command| command[2] })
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

  def test_systemd_refuses_paths_it_would_rewrite
    %w[$x 100% a"b a\\b].each do |name|
      @install = File.join(@directory, name)
      write_install
      assert_match(/systemd would change/, refusal { schedule('linux').apply('daily') }, name)
    end
    refute_path_exists File.join(@home, '.config/systemd/user/shaka-update.service')
  end

  def test_a_failed_start_reports_its_output_and_leaves_no_files
    assert_includes refusal { schedule('darwin', runner: scheduler(failing: 'bootstrap', times: 2)).apply('daily') },
                    'bootstrap failed'
    assert_empty Dir.children(File.join(@home, LAUNCH_AGENTS))
  end

  # The real runner with an empty PATH, so no scheduler program can be found or started.
  def test_a_missing_scheduler_program_is_reported_without_files
    schedule = Shaka::Install::Schedule.new(directory: @install, home: @home, platform: 'linux', env: default_env)
    assert_match(/systemctl/, refusal { with_path(File.join(@directory, 'empty')) { schedule.apply('daily') } })
    assert_empty Dir.children(File.join(@home, '.config/systemd/user'))
  end

  def test_without_directory_the_registered_checkout_running_the_helper_is_scheduled
    command = Shaka::Install::Command.new(@install)
    command.send(:parser).parse!(%w[--schedule daily])
    assert_equal @install, command.send(:schedule_directory)
    assert_equal File.join(Dir.home, '.local/share/shaka/source'),
                 Shaka::Install::Command.new(@directory).tap { |other| other.send(:parser).parse!(%w[--schedule off]) }
                                        .send(:schedule_directory)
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

  def test_daily_refuses_a_loaded_job_it_has_no_file_for
    @loaded = true
    assert_match(/run install --schedule off first/, refusal { schedule('darwin').apply('daily') })
    refute_path_exists File.join(@home, LAUNCH_AGENTS)
  end

  def test_off_keeps_a_job_that_stays_loaded
    capture_io { schedule('darwin').apply('daily') }
    assert_includes refusal { schedule('darwin', runner: scheduler(failing: 'bootout')).apply('off') }, 'bootout failed'
    assert_path_exists File.join(@home, LAUNCH_AGENTS, 'com.shakacode.shaka-update.plist')
  end

  def test_a_refused_bootstrap_is_retried_once
    capture_io { schedule('darwin', runner: scheduler(failing: 'bootstrap')).apply('daily') }
    assert_equal(%w[print bootout bootstrap bootstrap], @calls.map { |command| command[1] })
  end

  private

  def with_path(path)
    saved = ENV.fetch('PATH', nil)
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = saved
  end
end
