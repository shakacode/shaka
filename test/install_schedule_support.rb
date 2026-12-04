# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'shaka/install/schedule'

# A temporary HOME and a stand-in installation, so no test reaches the real install, launchd, or systemd.
module InstallScheduleSupport
  LOADS = { 'bootstrap' => true, 'enable' => true, 'bootout' => false, 'disable' => false }.freeze

  def setup
    skip 'install --schedule writes launchd and systemd jobs, never Windows tasks' if Gem.win_platform?
    @directory = File.realpath(Dir.mktmpdir('shaka-schedule'))
    @home = File.join(@directory, 'home')
    @install = File.join(@directory, 'install & copy')
    write_install
    @log = File.join(@directory, 'calls.jsonl')
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  private

  def default_env = { 'SHAKA_CALL_LOG' => @log, 'PATH' => '/opt/bin:/usr/bin' }

  # A stand-in scheduler: it records each command, remembers whether the job is loaded, and fails the named
  # action the given number of times.
  def scheduler(failing: nil, times: 1)
    @calls ||= []
    lambda { |command|
      @calls << command
      action = command[1] == '--user' ? command[2] : command[1]
      next ['', @loaded == true] if %w[print is-enabled].include?(action)
      next ["#{action} failed", false] if action == failing && (times -= 1) >= 0

      @loaded = LOADS.fetch(action, @loaded)
      ['', true]
    }
  end

  def refusal(&) = assert_raises(ArgumentError, &).message

  def schedule(platform, directory: @install, runner: scheduler, env: default_env)
    Shaka::Install::Schedule.new(directory:, home: @home, platform:, env:, runner:)
  end

  def write_install
    FileUtils.mkdir_p([File.join(@install, '.git'), File.dirname(installed_helper)])
    File.write(File.join(@install, '.git', 'shaka-install.json'), JSON.generate(record))
    File.write(installed_helper, "#!/bin/sh\n", perm: 0o755)
  end

  def installed_helper = File.join(@install, 'skills/shaka/scripts/shaka')

  def record
    { 'schema_version' => 1, 'directory' => @install, 'repository' => 'https://github.com/shakacode/shaka.git',
      'revision' => '0' * 40, 'branch' => 'main',
      'targets' => [{ 'directory' => File.join(@home, '.claude/skills'), 'names' => ['shaka'] }] }
  end
end
