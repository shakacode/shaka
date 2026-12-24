# frozen_string_literal: true

require_relative 'session'
require_relative 'suite_pool'

# The regular Minitest suite, one file at a time, so a file that cannot load
# or does not exit is listed and the others still run. Files in known-failures.txt often fail on Windows,
# so only another file's failure fails the suite. That file runs once more first, because some files
# fail there only now and then. A new failure inside a listed file is not noticed.
class WindowsSuite < WindowsSession
  KNOWN_FAILURES = '.github/windows/known-failures.txt'
  FILE_SECONDS = 90

  def call
    puts "suite workers=#{worker_count} file-timeout=#{FILE_SECONDS}s"
    failed = run_files(suite_files)
    @ok = nothing_new_broke?(failed, run_again(failed - known_failures))
    self
  end

  def suite_child_env = { 'BUNDLE_GEMFILE' => File.join(root, 'Gemfile') }

  def suite_file_command(file) = [bundle_command, 'exec', RbConfig.ruby, '-Itest', file]

  private

  def run_files(files) = WindowsSuitePool.new(self, workers: worker_count, seconds: FILE_SECONDS).run(files)

  # Names the files first, in case the job runs out of time.
  def run_again(files)
    puts "RUNNING AGAIN #{files.sort.join(' ')}" if files.any?
    run_files(files)
  end

  # Also names the files that broke and the listed ones that passed.
  def nothing_new_broke?(failed, failed_twice)
    puts "suite failed files=#{failed.size} known=#{(failed & known_failures).size} new=#{failed_twice.size}"
    failed_twice.each { |file| puts "NEW WINDOWS FAILURE #{file}" }
    (known_failures - failed).each { |file| puts "LISTED FILE PASSED #{file}: if it keeps passing, unlist it" }
    failed_twice.empty?
  end

  def known_failures
    @known_failures ||= File.readlines(File.join(root, KNOWN_FAILURES), chomp: true)
                            .reject { |line| line.empty? || line.start_with?('#') }
  end

  def worker_count
    count = Integer(ENV.fetch('SHAKA_TEST_WORKERS', '2'))
    [count, 1].max
  end

  def suite_files = Dir.glob('test/**/*_test.rb', base: root).sort
end
