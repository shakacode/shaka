# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'shaka/install/schedule'

# A temporary HOME and a stand-in installation, so no test reaches the real install, launchd, or systemd.
module InstallScheduleSupport
  def setup
    skip 'install --schedule writes launchd and systemd jobs, never Windows tasks' if Gem.win_platform?
    @directory = File.realpath(Dir.mktmpdir('shaka-schedule'))
    @home = File.join(@directory, 'home')
    @install = File.join(@directory, 'install 100%"\\$x')
    write_install
    @log = File.join(@directory, 'calls.jsonl')
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  private

  def default_env = { 'SHAKA_CALL_LOG' => @log, 'PATH' => '/opt/bin:/usr/bin' }

  def runner_failing(name, times: 1, loaded: true)
    lambda { |command|
      @calls << command
      fail_now = command[1] == name && (times -= 1) >= 0
      if command[1] == 'print'
        ['', loaded]
      else
        [fail_now ? "#{name} failed" : '', !fail_now]
      end
    }
  end

  def refusal(&) = assert_raises(ArgumentError, &).message

  def schedule(platform, directory: @install, runner: nil, env: default_env)
    @calls ||= []
    runner ||= lambda { |command|
      @calls << command
      ['', true]
    }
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

  def write_calls(records)
    lines = records.map { |record| record.is_a?(String) ? record : JSON.generate(record) }
    File.write(@log, "#{lines.join("\n")}\n")
  end
end
