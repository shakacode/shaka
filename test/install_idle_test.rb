# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'shaka/install/idle'

# Each helper call appends to the call log as it ends, so the log's modification time is the last call's end.
class InstallIdleTest < Minitest::Test
  include InstallScheduleSupport

  NOW = Time.utc(2026, 12, 1, 12)

  def test_a_call_that_ended_within_the_hour_is_recent
    touch(NOW - 600)
    assert_equal NOW - 600, recent_call
  end

  def test_an_older_or_future_log_reads_as_quiet
    [NOW - 3600, NOW + 600].each do |time|
      touch(time)
      assert_nil recent_call, time.to_s
    end
  end

  def test_a_missing_or_disabled_call_log_reads_as_quiet
    [File.join(@directory, 'none'), 'off'].each do |path|
      assert_nil Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => path }, now: NOW)
    end
  end

  private

  def touch(time)
    File.write(@log, "{}\n")
    File.utime(time, time, @log)
  end

  def recent_call = Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => @log }, now: NOW)
end
