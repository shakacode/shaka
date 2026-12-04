# frozen_string_literal: true

require_relative 'install_schedule_support'

# What --schedule refuses, so it never replaces a working job or touches one Shaka did not write.
class InstallScheduleSafetyTest < Minitest::Test
  include InstallScheduleSupport

  LAUNCH_AGENTS = 'Library/LaunchAgents'
  PLIST = 'Library/LaunchAgents/com.shakacode.shaka-update.plist'

  def test_refuses_a_missing_install_an_unknown_choice_and_other_platforms
    assert_match(/No Shaka installation/, refusal { schedule('darwin', directory: @directory).apply('daily') })
    File.write(File.join(@install, '.git', 'shaka-install.json'), '{}')
    assert_match(/Installation record does not match/, refusal { schedule('darwin').apply('daily') })
    assert_match(/daily or off/, refusal { schedule('darwin').apply('weekly') })
    assert_match(/Task Scheduler/, refusal { schedule(nil) })
  end

  def test_refuses_an_installation_in_the_settings_folder
    @install = File.join(@home, '.agents', 'shaka')
    write_install
    assert_match(/settings folder/, refusal { schedule('darwin').apply('daily') })
  end

  def test_systemd_refuses_paths_it_would_rewrite
    %w[$x 100% a"b a\\b].each do |name|
      @install = File.join(@directory, name)
      write_install
      assert_match(/systemd would change/, refusal { schedule('linux').apply('daily') }, name)
    end
    refute_path_exists File.join(@home, '.config/systemd/user/shaka-update.service')
  end

  def test_a_second_daily_is_refused_and_keeps_the_working_job
    capture_io { schedule('darwin').apply('daily') }
    assert_match(/already scheduled; run install --schedule off first/, refusal { schedule('darwin').apply('daily') })
    assert @loaded
  end

  def test_a_failed_start_reports_its_output_and_leaves_no_files
    assert_includes refusal { schedule('darwin', runner: scheduler(failing: 'bootstrap', times: 2)).apply('daily') },
                    'bootstrap failed'
    assert_empty Dir.children(File.join(@home, LAUNCH_AGENTS))
  end

  def test_a_failed_state_query_is_an_error_not_absence
    failing = ->(command) { command[1] == 'print' ? ['Bad request.', false] : ['', true] }
    assert_match(/launchctl print .* failed: Bad request/, refusal do
      schedule('darwin', runner: failing).apply('daily')
    end)
    refute_path_exists File.join(@home, PLIST)
  end

  def test_a_job_file_it_did_not_write_is_refused_and_kept
    FileUtils.mkdir_p(File.join(@home, LAUNCH_AGENTS))
    File.write(File.join(@home, PLIST), 'mine')

    %w[daily off].each do |choice|
      assert_match(/not written by install --schedule/, refusal { schedule('darwin').apply(choice) })
    end
    assert_equal 'mine', File.read(File.join(@home, PLIST))
  end

  def test_a_loaded_job_from_another_file_is_left_alone
    @loaded = true
    @loaded_path = '/Library/LaunchAgents/elsewhere.plist'
    assert_match(/loaded from #{@loaded_path}/, refusal { schedule('darwin').apply('daily') })
    assert_match(/remove that job yourself/, refusal { schedule('darwin').apply('off') })
    assert_equal(%w[print print], @calls.map { |command| command[1] })
  end

  def test_off_keeps_a_job_that_stays_loaded
    capture_io { schedule('darwin').apply('daily') }
    assert_includes refusal { schedule('darwin', runner: scheduler(failing: 'bootout')).apply('off') }, 'bootout failed'
    assert_path_exists File.join(@home, PLIST)
  end

  def test_a_refused_bootstrap_is_retried_once
    capture_io { schedule('darwin', runner: scheduler(failing: 'bootstrap')).apply('daily') }
    assert_equal(%w[print bootstrap bootstrap], @calls.map { |command| command[1] })
  end

  # The real runner with an empty PATH, so no scheduler program can be found or started.
  def test_a_missing_scheduler_program_is_an_error_before_any_file_is_written
    schedule = Shaka::Install::Schedule.new(directory: @install, home: @home, platform: 'linux', env: default_env)
    saved = ENV.fetch('PATH', nil)
    ENV['PATH'] = File.join(@directory, 'empty')
    assert_match(/systemctl/, refusal { schedule.apply('daily') })
    refute_path_exists File.join(@home, '.config/systemd/user')
  ensure
    ENV['PATH'] = saved
  end
end
