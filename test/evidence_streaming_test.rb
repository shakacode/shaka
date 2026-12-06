# frozen_string_literal: true

require 'io/wait'
require_relative 'evidence_fixture'
require 'shaka/evidence/tree_watch'

# Helpers for streaming checks that wait on a gate file so tests observe live output before exit.
module StreamingCheckHelpers
  GATE_SCRIPT = <<~RUBY
    $stdout.sync = true
    $stderr.sync = true
    puts 'out-before-gate'
    warn 'err-before-gate'
    gate = ARGV.fetch(0)
    sleep 0.05 until File.exist?(gate)
    puts 'after-gate'
  RUBY
  STREAM_TIMEOUT = 30

  def read_until(io, needles, timeout: STREAM_TIMEOUT)
    buffer = +''
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until needles.all? { |needle| buffer.include?(needle) }
      remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      break unless remaining.positive? && io.wait_readable(remaining)

      buffer << io.readpartial(4096)
    end
    buffer
  rescue IOError
    buffer
  end

  def with_gate_check(root)
    Dir.mktmpdir('shaka-stream-gate-') do |dir|
      gate = File.join(dir, 'go')
      write_ruby_check(root, gate)
      yield gate, git(root, 'rev-parse', 'HEAD')
    end
  end

  def write_ruby_check(root, gate)
    path = File.join(root, '.agents/shaka/bin/test')
    script = "#!/usr/bin/env ruby\nARGV.replace([#{gate.inspect}])\n#{GATE_SCRIPT}"
    File.binwrite(path, script)
    File.chmod(0o755, path)
    git(root, 'add', '-A')
    commit(root)
  end

  def run_watch_streaming(command, root:, windows: Shaka::ExecutableFile.windows?, tree: nil)
    read_end, write_end = IO.pipe
    watch = Shaka::Evidence::TreeWatch.new(command, root:, tree:, interval: 0.2, windows:)
    runner = Thread.new { watch.run(stderr: write_end) }
    yield read_end, runner
  ensure
    write_end&.close unless write_end&.closed?
    read_end&.close unless read_end&.closed?
  end

  def release_gate(gate)
    File.write(gate, '') if Dir.exist?(File.dirname(gate)) && !File.exist?(gate)
  end

  def assert_live_pair(text)
    assert_includes text, 'out-before-gate'
    assert_includes text, 'err-before-gate'
  end
end

# Verifies that `shaka evidence run` streams child output to stderr while the check is running
# instead of holding it until exit, while reserving stdout strictly for the JSON result.
class EvidenceStreamingTest < Minitest::Test
  include EvidenceFixture
  include StreamingCheckHelpers

  def test_tree_watch_streams_stdout_and_stderr_before_exit
    assert_streams_before_exit(windows: Shaka::ExecutableFile.windows?)
  end

  def test_windows_tree_watch_streams_stdout_and_stderr_before_exit
    assert_streams_before_exit(windows: true)
  end

  def test_evidence_run_cli_streams_to_stderr_and_keeps_stdout_json
    with_checkout do |root, _ref|
      with_gate_check(root) { |gate, head| assert_cli_streams_live(root, head, gate) }
    end
  end

  def test_interrupt_keeps_output_streamed_before_stop
    Dir.mktmpdir('shaka-stream-int-') do |root|
      command = [RbConfig.ruby, '-e', '$stdout.sync = true; puts "before-interrupt"; sleep 60']
      run_watch_streaming(command, root:) do |read_end, runner|
        runner.report_on_exception = false
        assert_includes read_until(read_end, ['before-interrupt']), 'before-interrupt'
        runner.raise(Interrupt)
        assert_raises(Interrupt) { runner.join }
      end
    end
  end

  def test_broken_stderr_pipe_still_runs_check_to_completion
    Dir.mktmpdir('shaka-stream-epipe-') do |root|
      read_end, write_end = IO.pipe
      read_end.close
      command = [RbConfig.ruby, '-e', '$stdout.write("x" * 131_072)']
      outcome = Shaka::Evidence::TreeWatch.new(command, root:, tree: nil).run(stderr: write_end)
      assert_predicate outcome.status, :success?
    ensure
      write_end&.close unless write_end&.closed?
    end
  end

  def test_output_before_mid_run_edit_is_preserved_alongside_stop_notice
    with_checkout do |root, _ref|
      tree = Shaka::Evidence::CandidateTree.capture(root:)
      command = [RbConfig.ruby, '-e', '$stdout.sync = true; puts "before-edit"; sleep 60']
      assert_edit_keeps_streamed_output(command, root, tree)
    end
  end

  private

  def assert_edit_keeps_streamed_output(command, root, tree)
    run_watch_streaming(command, root:, tree:) do |read_end, runner|
      assert_includes read_until(read_end, ['before-edit']), 'before-edit'
      File.write(File.join(root, 'edited.txt'), "change\n")
      assert_predicate runner.value, :stopped?
      assert_includes read_until(read_end, ['worktree changed mid-run']), 'worktree changed mid-run'
    end
  end

  def assert_streams_before_exit(windows:)
    Dir.mktmpdir('shaka-stream-') do |root|
      gate = File.join(root, 'go')
      run_watch_streaming([RbConfig.ruby, '-e', GATE_SCRIPT, gate], root:, windows:) do |read_end, runner|
        verify_live_watch(read_end, runner, gate)
      ensure
        release_gate(gate)
        runner&.join(5)
      end
    end
  end

  def verify_live_watch(read_end, runner, gate)
    assert_live_pair(read_until(read_end, %w[out-before-gate err-before-gate]))
    assert_predicate runner, :alive?
    File.write(gate, '')
    assert_predicate runner.value.status, :success?
    assert_includes read_until(read_end, ['after-gate']), 'after-gate'
  end

  def assert_cli_streams_live(root, head, gate)
    args = [*SHAKA_COMMAND, 'evidence', 'run', '--root', root, '--ref', head,
            '--repository', 'shakacode/shaka', '--command', 'test']
    Open3.popen3(*args) do |input, stdout, stderr, waiter|
      input.close
      verify_cli_stream(stdout, stderr, waiter, gate)
    ensure
      release_gate(gate)
    end
  end

  def verify_cli_stream(stdout, stderr, waiter, gate)
    assert_live_pair(read_until(stderr, %w[out-before-gate err-before-gate]))
    assert_predicate waiter, :alive?
    refute stdout.wait_readable(0.1), 'stdout should stay empty until the JSON result'
    File.write(gate, '')
    assert_predicate waiter.value, :success?
    assert_equal 'completed', JSON.parse(stdout.read).fetch('status')
    assert_includes stderr.read, 'after-gate'
  end
end
