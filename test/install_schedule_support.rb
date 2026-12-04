# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'

# A temporary HOME and a stand-in installation, so no test reaches the real install, launchd, or systemd.
module InstallScheduleSupport
  def setup
    skip 'install --schedule writes launchd and systemd jobs, never Windows tasks' if Gem.win_platform?
    @directory = Dir.mktmpdir('shaka-schedule')
    @home = File.join(@directory, 'home')
    @install = File.join(@directory, 'install 100%"\\')
    FileUtils.mkdir_p([File.join(@install, '.git'), File.dirname(installed_helper)])
    File.write(File.join(@install, '.git', 'shaka-install.json'), '{}')
    File.write(installed_helper, "#!/bin/sh\n", perm: 0o755)
    @log = File.join(@directory, 'calls.jsonl')
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  private

  def installed_helper = File.join(@install, 'skills/shaka/scripts/shaka')

  def write_calls(records)
    lines = records.map { |record| record.is_a?(String) ? record : JSON.generate(record) }
    File.write(@log, "#{lines.join("\n")}\n")
  end
end
