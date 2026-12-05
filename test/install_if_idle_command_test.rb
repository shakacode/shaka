# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'open3'

# Runs the helper in a child process with HOME in a temporary folder, so the real installation stays untouched.
class InstallIfIdleCommandTest < Minitest::Test
  HELPER = File.expand_path('../skills/shaka/scripts/shaka', __dir__)

  def setup
    skip 'The helper launcher is a POSIX shell script' if Gem.win_platform?
    @directory = Dir.mktmpdir('shaka-if-idle')
    @log = File.join(@directory, 'calls.jsonl')
    File.write(@log, "{}\n")
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_an_update_skips_after_recent_use
    output, status = update
    assert_predicate status, :success?, output
    assert_includes output, 'Skipped the update: Shaka ran at'
  end

  def test_an_update_proceeds_after_a_quiet_hour
    File.utime(Time.now - 7200, Time.now - 7200, @log)
    output, = update
    refute_includes output, 'Skipped the update'
    assert_includes output, 'No Shaka installation is registered'
  end

  def test_if_idle_needs_update
    assert_includes helper('install', '--if-idle').first, '--if-idle requires --update'
  end

  private

  def update = helper('install', '--update', '--if-idle', '--directory', File.join(@directory, 'absent'))

  def helper(*)
    Open3.capture2e({ 'HOME' => File.join(@directory, 'home'), 'SHAKA_CALL_LOG' => @log }, HELPER, *)
  end
end
