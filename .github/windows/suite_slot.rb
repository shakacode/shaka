# frozen_string_literal: true

require 'fileutils'
require 'tempfile'
require 'tmpdir'

# Owns one suite child's process status, temporary log, and parent-owned template cache directory.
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

  attr_reader :file, :pid, :deadline, :templates, :status, :expired, :stop_attempts

  def initialize(file:, pid:, log:, templates:, deadline:)
    @file = file
    @pid = pid
    @log = log
    @templates = templates
    @deadline = deadline
    @stop_attempts = 0
  end

  def finished?
    finished = Process.wait2(@pid, Process::WNOHANG)
    return false unless finished

    @status = finished.last
    true
  rescue Errno::ECHILD
    false
  end

  def stop(session, grace_seconds:, &clock)
    @expired = true
    @stop_attempts += 1
    session.stop(@pid)
    @status = wait_briefly(yield + grace_seconds, &clock)&.last
  end

  def read_log
    output = File.read(@log.path)
    close_log
    output
  end

  def close_log
    @log.close! unless @log.closed?
  rescue SystemCallError
    @log.close unless @log.closed?
  end

  def exited?(session) = !@status.nil? || !session.alive?(@pid)

  def cleanup(session)
    close_log
    return true unless @templates
    return false unless exited?(session)

    delete_templates
  end

  private

  def delete_templates
    remove_templates(@templates) if File.exist?(@templates)
    @templates = nil
    true
  rescue Errno::ENOENT
    @templates = nil
    true
  rescue SystemCallError
    false
  end

  def remove_templates(path) = FileUtils.remove_entry(path)

  def wait_briefly(grace)
    loop do
      found = Process.wait2(@pid, Process::WNOHANG)
      return found if found || yield >= grace

      sleep 0.05
    end
  rescue Errno::ECHILD
    nil
  end
end
