# frozen_string_literal: true

require_relative 'session'
require_relative 'suite_pool'

# The regular Minitest suite, one file at a time, so a file that cannot load
# or does not exit is listed and the others still run. Files in known-failures.txt often fail on Windows,
# so only another file's failure fails the suite. A new failure inside a listed file is not noticed.
class WindowsSuite < WindowsSession
  KNOWN_FAILURES = '.github/windows/known-failures.txt'
  FILE_SECONDS = 90

  def call
    puts "suite workers=#{worker_count} file-timeout=#{FILE_SECONDS}s"
    @ok = nothing_new_broke?(WindowsSuitePool.new(self, workers: worker_count, seconds: FILE_SECONDS).run(suite_files))
    self
  end

  def suite_child_env = { 'BUNDLE_GEMFILE' => File.join(root, 'Gemfile') }

  def suite_file_command(file) = [bundle_command, 'exec', RbConfig.ruby, '-Itest', file]

  private

  # Names the files that broke or, when none did, the listed ones that passed.
  def nothing_new_broke?(failed)
    broke = failed - known_failures
    puts "suite failed files=#{failed.size} known=#{(failed & known_failures).size} new=#{broke.size}"
    broke.each { |file| puts "NEW WINDOWS FAILURE #{file}" }
    return false if broke.any?

    (known_failures - failed).each { |file| puts "LISTED FILE PASSED #{file}: if it keeps passing, unlist it" }
    true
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
