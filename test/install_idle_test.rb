# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'shaka/install/idle'

# Each helper call appends to the call log as it ends, so the log's modification time is the last call's end.
class InstallIdleTest < Minitest::Test
  NOW = Time.utc(2026, 12, 1, 12)

  def setup
    @directory = Dir.mktmpdir('shaka-idle')
    @log = File.join(@directory, 'calls.jsonl')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_a_call_that_ended_within_the_hour_is_recent
    touch(NOW - 600)
    assert_equal NOW - 600, recent_call
  end

  # The clock is read after the log, so a call that just ended counts even without a fixed now.
  def test_a_log_written_just_now_counts
    File.write(@log, "{}\n")
    refute_nil Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => @log })
  end

  def test_an_older_or_future_log_reads_as_quiet
    [NOW - 3600, NOW + 600].each do |time|
      touch(time)
      assert_nil recent_call, time.to_s
    end
  end

  # The directory's time is within the hour, so only the regular-file check makes it read as quiet.
  def test_a_missing_disabled_or_directory_call_log_reads_as_quiet
    File.utime(NOW - 600, NOW - 600, @directory)
    [File.join(@directory, 'none'), 'off', @directory].each do |path|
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
