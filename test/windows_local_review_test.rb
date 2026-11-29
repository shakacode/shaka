# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/local_review/runner'

# Starts and watches the reviewer stand-ins these tests stop.
module WindowsReviewProcesses
  private

  # A reviewer that records its pid and waits; returns once the pid is on disk.
  def start_reviewer(file)
    reviewer = Thread.new do
      capture(['File.write(ARGV[0], Process.pid.to_s); sleep 120', file], stdin_data: nil, timeout: 120)
    end
    reviewer.report_on_exception = false
    deadline = clock + 30
    sleep 0.1 until File.size?(file) || !reviewer.alive? || clock > deadline
    reviewer
  end

  def pid_file = @pid_file ||= File.join(Dir.mktmpdir('shaka-windows-review'), 'pid')

  def end_descendant
    Process.kill('KILL', Integer(File.read(pid_file))) if File.file?(pid_file)
  rescue Errno::ESRCH
    nil
  end

  # Whether PID is still alive after a few seconds' grace for an exit already under way.
  def running?(pid)
    deadline = clock + 5
    sleep 0.2 while Process.kill(0, pid) && clock <= deadline
    true
  rescue Errno::ESRCH
    false
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

class WindowsReviewGitDirectoryTest < Minitest::Test
  PROCESS = Shaka::LocalReviewProcess
  RECORD_LAUNCH = 'require "json"; puts JSON.generate([File.realpath(Dir.pwd), Dir.children("."), ARGV])'

  def test_checkout_read_starts_outside_the_checkout_with_the_same_git_arguments
    assert_neutral_git_launch('status', '--porcelain', '--untracked-files=all') do |runner, git, args|
      runner.send(:capture, git, *args)
    end
  end

  def test_trusted_settings_read_uses_the_same_neutral_launch
    assert_neutral_git_launch('rev-parse', '--verify', 'HEAD') do |runner, _git, args|
      runner.send(:bounded_git, *args).first
    end
  end

  def test_candidate_temporary_directory_is_refused_before_settings_probe_launch
    tmpdir = ENV.fetch('TMPDIR', nil)
    with_candidate do |runner, root|
      ENV['TMPDIR'] = root
      error = assert_raises(Shaka::Error) do
        record_git_launch { runner.send(:bounded_git, '-C', root, 'rev-parse', '--verify', 'HEAD').first }
      end
      assert_includes error.message, 'inside the candidate checkout'
    end
  ensure
    ENV['TMPDIR'] = tmpdir
  end

  private

  def assert_neutral_git_launch(*command)
    with_candidate do |runner, root|
      git = runner.send(:git_executable)
      args = ['-C', root, *command]
      directory, entries, arguments = record_git_launch { yield runner, git, args }

      assert_equal [git, *args], arguments
      refute Shaka::LocalReviewExecutable.candidate_owned?(directory, root, windows: true),
             'expected Git to start outside the candidate checkout'
      assert_empty entries
      refute_path_exists directory, 'expected the temporary launch directory to be removed'
    end
  end

  def with_candidate
    Dir.mktmpdir('candidate checkout ') do |candidate|
      root = File.realpath(candidate)
      Dir.mkdir(File.join(root, '.git'))
      yield Shaka::LocalReviewRunner.new(root:, timeout_seconds: 30), root
    end
  end

  def record_git_launch
    original = PROCESS.method(:capture)
    windows = PROCESS.windows
    PROCESS.windows = true
    PROCESS.define_singleton_method(:capture) do |arguments, **options|
      original.call([RbConfig.ruby, '-e', RECORD_LAUNCH, '--', *arguments], **options)
    end
    JSON.parse(yield)
  ensure
    PROCESS.windows = windows
    PROCESS.define_singleton_method(:capture, original)
  end
end

# Native Windows has no process groups, so a reviewer or its Git starts in Shaka's own group and
# a job object ends it. These run the Windows branch here; the hosted windows job runs it for real.
class WindowsLocalReviewTest < Minitest::Test
  include WindowsReviewProcesses

  def setup
    @windows = Shaka::LocalReviewProcess.windows
    Shaka::LocalReviewProcess.windows = true
  end

  def teardown
    Shaka::LocalReviewProcess.windows = @windows
  end

  def test_capture_starts_without_a_process_group
    script = 'print $stdin.read.upcase, " ", Process.respond_to?(:getpgid) ? Process.getpgid(0) : 0; exit 3'
    output, _error, status = capture([script], stdin_data: 'diff', timeout: 30)

    assert_equal 3, status.exitstatus
    text, group = output.split
    assert_equal 'DIFF', text
    assert_equal Process.getpgid(0), Integer(group) unless windows_host?
  end

  def test_an_interrupted_capture_ends_the_reviewer
    reviewer = start_reviewer(pid_file)
    reviewer.raise(Interrupt)

    assert_raises(Interrupt) { reviewer.join(15) }
    refute running?(Integer(File.read(pid_file))), 'the reviewer outlived the interrupt'
  ensure
    end_descendant
  end

  def test_an_error_during_capture_ends_the_reviewer
    reviewer = start_reviewer(pid_file)
    reviewer.raise(IOError, 'stream failed')

    assert_raises(IOError) { reviewer.join(15) }
    refute running?(Integer(File.read(pid_file))), 'the reviewer outlived the error'
  ensure
    end_descendant
  end

  # A second stop would find the job already closed and report a limitation the first stop avoided.
  def test_a_windows_capture_stops_its_check_only_once
    stops = []
    check = Object.new
    check.define_singleton_method(:stop) { (stops << :stop) && nil }
    capture = Shaka::LocalReviewWindowsCapture.new
    capture.instance_variable_set(:@check, check)
    2.times { capture.send(:stop) }

    assert_equal [:stop], stops
  end

  # Git's blob sizes count bytes, so a Windows text-mode pipe that rewrote line endings broke the
  # commit export on the hosted job.
  def test_capture_passes_line_endings_through_both_ways
    script = '$stdin.binmode; $stdout.binmode; print $stdin.read.bytesize, "|a\\r\\nb\\n"'
    output, _error, status = capture([script], stdin_data: "x\ny\n", timeout: 30)

    assert_predicate status, :success?
    assert_equal "4|a\r\nb\n", output
  end

  # Off Windows no job exists, as when adoption fails there, so the stop ends the live leader
  # through Ruby's handle and says what it could not cover.
  def test_timeout_without_a_job_ends_the_leader_and_reports_the_limit
    skip 'Windows adopts the reviewer into a job' if windows_host?

    started = clock
    status = nil
    assert_output(nil, /no Windows job ended this check/) do
      _output, _error, status = capture(['sleep 120'], stdin_data: nil, timeout: 1)
    end

    assert_nil status
    assert_operator clock - started, :<, 30
  end

  # The leader has exited and been reaped, so its pid may already name an unrelated process.
  def test_drain_timeout_sends_nothing_to_the_reaped_leader
    signals = with_recorded_kills do
      _output, _error, status = capture([LEAVE_DESCENDANT, pid_file], stdin_data: nil, timeout: 30)

      assert_instance_of Shaka::LocalReviewProcess::DrainTimeout, status
    end

    assert_empty signals
  ensure
    end_descendant
  end

  # Only the job still names a descendant whose leader exited, as a reviewer's helper can be.
  def test_windows_drain_timeout_ends_the_descendant
    skip 'needs Windows job objects' unless windows_host?

    _output, _error, status = capture([LEAVE_DESCENDANT, pid_file], stdin_data: nil, timeout: 30)

    assert_instance_of Shaka::LocalReviewProcess::DrainTimeout, status
    refute running?(Integer(File.read(pid_file))), 'the descendant outlived the stop'
  end

  # The sleep lets the job hold the leader before it starts a descendant.
  LEAVE_DESCENDANT = <<~RUBY
    sleep 1
    pid = spawn(RbConfig.ruby, '-e', 'sleep 120')
    File.write(ARGV.fetch(0), pid.to_s)
  RUBY

  private

  def capture(script, stdin_data:, timeout:)
    Shaka::LocalReviewProcess.capture([RbConfig.ruby, '-e', *script], stdin_data:, chdir: Dir.tmpdir, timeout:)
  end

  def with_recorded_kills
    signals = []
    original = Process.method(:kill)
    Process.define_singleton_method(:kill) { |*call| signals << call }
    yield
    signals
  ensure
    Process.define_singleton_method(:kill, original)
  end

  def windows_host? = Shaka::ExecutableFile.windows?
end
