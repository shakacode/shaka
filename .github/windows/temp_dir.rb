# frozen_string_literal: true

require 'fileutils'
require 'find'
require 'tmpdir'

# Temporary directory cleanup that clears read-only attributes (such as Git packfiles) and
# retries transient Windows file-handle locks without masking an error raised inside the block.
module WindowsTempDir
  CLEANUP_ERRORS = [Errno::EACCES, Errno::EBUSY, Errno::ENOTEMPTY, Errno::EPERM].freeze
  RETRY_DELAYS = [0.1, 0.2, 0.5, 1.0, 2.0].freeze

  module_function

  def with(prefix, retry_delays: RETRY_DELAYS, sleeper: Kernel.method(:sleep))
    directory = Dir.mktmpdir(prefix)
    completed = false
    result = yield directory
    completed = true
    result
  ensure
    remove(directory, retry_delays:, sleeper:, suppress_errors: !completed) if directory
  end

  def remove(directory, retry_delays: RETRY_DELAYS, sleeper: Kernel.method(:sleep), suppress_errors: false)
    return if retry_delays.any? do |delay|
      removed = remove_once?(directory)
      sleeper.call(delay) unless removed
      removed
    end

    remove_once?(directory, final_failure: suppress_errors ? :warn : :raise)
  end

  def remove_once?(directory, final_failure: nil)
    return true unless File.exist?(directory)

    make_writable(directory)
    FileUtils.remove_entry(directory)
    true
  rescue Errno::ENOENT, *CLEANUP_ERRORS => e
    return true if e.is_a?(Errno::ENOENT) && !File.exist?(directory)

    report_failure(e, final_failure)
    false
  end

  def report_failure(error, final_failure)
    raise error if final_failure == :raise

    puts "  cleanup: #{error.class}: #{error.message}" if final_failure == :warn
  end

  def make_writable(directory)
    Find.find(directory) do |path|
      stat = File.lstat(path)
      next if stat.symlink?

      File.chmod(stat.directory? ? 0o700 : 0o600, path)
    rescue SystemCallError
      nil
    end
  rescue Errno::ENOENT
    nil
  end
end
