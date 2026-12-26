# frozen_string_literal: true

require 'rbconfig'
require 'tempfile'

# Runs several exercise sections at once, each in its own process, and prints each section's whole
# output in turn, so one section's failure neither stops nor hides the others.
class WindowsSideBySide
  def initialize(command, sections)
    @command = command
    @sections = sections
  end

  # True only when every section passed.
  def call = @sections.map { |section| start(section) }.map { |run| passed?(run) }.all?

  private

  # The log is a file rather than a pipe, so a section that prints a lot never waits for a reader.
  def start(section)
    log = Tempfile.new("windows-#{section}")
    { section:, log:, pid: Process.spawn(RbConfig.ruby, @command, section, out: log.path, err: %i[child out]) }
  end

  # Waits for the section and prints its output.
  def passed?(run)
    status = Process.wait2(run[:pid]).last
    puts "::group::#{run[:section]}", File.binread(run[:log].path), '::endgroup::'
    run[:log].close!
    puts "#{status.success? ? 'PASS' : 'FAIL'} section #{run[:section]}"
    status.success?
  end
end
