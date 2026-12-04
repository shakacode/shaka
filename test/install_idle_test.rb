# frozen_string_literal: true

require_relative 'install_schedule_support'
require 'time'
require 'shaka/install/idle'

class InstallIdleTest < Minitest::Test
  include InstallScheduleSupport

  NOW = Time.utc(2026, 12, 1, 12)

  def test_reads_the_latest_call_end_and_ignores_installer_records_and_noise
    write_calls(['not json', { 'command' => 'install', 'at' => (NOW - 60).iso8601 },
                 { 'command' => 'review run', 'at' => (NOW - 7200).iso8601, 'duration_ms' => 3_660_000 }])

    assert_equal NOW - 3540, recent_call(NOW)
    assert_nil recent_call(NOW + 120)
  end

  # Records are appended as calls end, so the reader goes back until it passes the start of the hour.
  def test_finds_a_recent_call_behind_more_than_the_first_read
    installs = Array.new(2000) { { 'command' => 'install', 'at' => (NOW - 30).iso8601, 'padding' => 'x' * 40 } }
    old, recent = [7200, 600].map { |age| { 'command' => 'pr', 'at' => (NOW - age).iso8601 } }
    write_calls([old, recent, *installs])

    assert_operator File.size(@log), :>, Shaka::Install::Idle::TAIL
    assert_equal NOW - 600, recent_call(NOW)
  end

  def test_a_missing_or_disabled_call_log_reads_as_quiet
    [File.join(@directory, 'none'), 'off'].each do |path|
      assert_nil Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => path })
    end
  end

  private

  def recent_call(now) = Shaka::Install::Idle.recent_call(env: { 'SHAKA_CALL_LOG' => @log }, now:)
end
