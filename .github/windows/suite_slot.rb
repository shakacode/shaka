# frozen_string_literal: true

require 'fileutils'
require 'tempfile'
require 'tmpdir'

# Owns one suite child's temporary log and parent-owned template cache directory.
class WindowsSuiteSlot
  def self.open(session, file, deadline)
    log = Tempfile.new('shaka-suite')
    templates = Dir.mktmpdir('shaka-gt')
    env = session.suite_child_env.merge('SHAKA_TEST_TEMPLATE_ROOT' => templates)
    pid = Process.spawn(env, *session.suite_file_command(file),
                        chdir: session.root, out: log.path, err: %i[child out])
    new(file:, pid:, log:, templates:, deadline:)
  rescue SystemCallError
    log&.close!
    FileUtils.rm_rf(templates) if templates
    raise
  end

  attr_reader :file, :pid, :deadline
  attr_accessor :status, :expired

  def initialize(file:, pid:, log:, templates:, deadline:)
    @file = file
    @pid = pid
    @log = log
    @templates = templates
    @deadline = deadline
  end

  def read_log
    output = File.read(@log.path)
    close_log
    output
  end

  def close_log = (@log.close! unless @log.closed?)

  def cleanup(session)
    close_log
    return unless @templates && (@status || !session.alive?(@pid))

    FileUtils.rm_rf(@templates)
    @templates = nil
  end
end
