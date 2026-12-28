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
    yield read_end, runner, watch
  ensure
    read_end&.close unless read_end&.closed?
    stop_runner(runner)
    write_end&.close unless write_end&.closed?
  end

  def release_gate(gate)
    File.write(gate, '') if Dir.exist?(File.dirname(gate)) && !File.exist?(gate)
  end

  def assert_live_pair(text)
    assert_includes text, 'out-before-gate'
    assert_includes text, 'err-before-gate'
  end

  def stop_runner(runner)
    return unless runner&.alive?

    runner.report_on_exception = false
    runner.raise(Interrupt)
    runner.join(5)
  rescue Interrupt
    nil
  end

  def alive?(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    loop do
      Process.kill(0, pid)
      return true if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
  rescue Errno::ESRCH
    false
  end

  def drain_and_close(sink, read_end, write_end)
    drainer = Thread.new { read_end.read }
    sink.close(timeout: 5)
    write_end.close
    drainer.value
  end

  def fill_sink(sink)
    chunk = 'x' * 8192
    60.times { sink.send(:enqueue, chunk, :out) }
    sleep 0.1
    60.times { sink.send(:enqueue, chunk, :out) }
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
      assert_equal({ 'output_truncated' => true }, outcome.output_fields)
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
    result = JSON.parse(stdout.read)
    assert_equal 'completed', result.fetch('status')
    refute result.key?('output_truncated')
    assert_includes stderr.read, 'after-gate'
  end
end

# Verifies that an open, full stderr pipe (stalled consumer) cannot stall a finite check,
# block mid-run edit stops or interrupt cleanup, leak the writer thread, or drop warnings.
class EvidenceStalledStderrTest < Minitest::Test
  include EvidenceFixture
  include StreamingCheckHelpers

  FLOOD_SCRIPT = <<~RUBY
    $stdout.sync = true
    File.write(ARGV.fetch(0), Process.pid.to_s)
    puts 'ready'
    chunk = 'x' * 8192
    loop { $stdout.write(chunk) }
  RUBY
  FINITE_FLOOD_SCRIPT = <<~RUBY
    $stdout.sync = true
    puts 'ready'
    chunk = 'x' * 8192
    128.times { $stdout.write(chunk) }
    File.write(ARGV.fetch(0), 'done')
  RUBY

  def test_stalled_stderr_pipe_still_stops_check_on_mid_run_edit
    with_checkout do |root, _ref|
      with_flooding_watch(root, tree: Shaka::Evidence::CandidateTree.capture(root:)) do |runner, pid, watch|
        File.write(File.join(root, 'edited.txt'), "change\n")
        assert runner.join(30), 'TreeWatch hung waiting on a stalled stderr pipe'
        assert_predicate runner.value, :stopped?
        refute alive?(pid), 'the check was left running'
        refute_predicate writer_for(watch), :alive?, 'stalled writer thread outlived TreeWatch#run'
      end
    end
  end

  def test_stalled_stderr_pipe_still_exits_on_interrupt
    Dir.mktmpdir('shaka-stalled-int-') do |root|
      with_flooding_watch(root, tree: nil) do |runner, pid, watch|
        runner.report_on_exception = false
        runner.raise(Interrupt)
        assert_raises(Interrupt) { assert runner.join(30), 'TreeWatch hung on interrupt with stalled stderr' }
        refute alive?(pid), 'the check was left running after interrupt'
        refute_predicate writer_for(watch), :alive?, 'stalled writer thread outlived interrupt'
      end
    end
  end

  def test_stalled_stderr_pipe_still_completes_a_finite_high_output_check
    Dir.mktmpdir('shaka-stalled-finite-') do |root|
      done_file = File.join(root, 'done')
      run_watch_streaming([RbConfig.ruby, '-e', FINITE_FLOOD_SCRIPT, done_file], root:) do |read_end, runner, watch|
        assert_includes read_until(read_end, ['ready']), 'ready'
        assert runner.join(30), 'TreeWatch hung on a finite check with stalled stderr'
        assert_stalled_finite_outcome(runner.value, done_file, watch)
      end
    end
  end

  def test_stdout_flood_does_not_evict_stderr_or_priority_warnings
    IO.pipe do |read_end, write_end|
      sink = Shaka::Evidence::OutputSink.new(write_end)
      fill_sink(sink)
      sink.send(:enqueue, "STDERR_FINAL_ERROR\n", :err)
      fill_sink(sink)
      sink.warn("shaka: priority-limitation\n")
      assert_priority_over_stderr(drain_and_close(sink, read_end, write_end), sink)
    end
  end

  def test_interrupt_after_begin_close_still_terminates_stalled_writer
    IO.pipe do |_read_end, write_end|
      sink = Shaka::Evidence::OutputSink.new(write_end)
      fill_sink(sink)
      sink.define_singleton_method(:begin_close) { super().tap { raise Interrupt } }
      assert_raises(Interrupt) { sink.close(timeout: 5) }
      refute_predicate sink.instance_variable_get(:@writer), :alive?, 'writer leaked after interrupt in close'
    end
  end

  private

  def assert_stalled_finite_outcome(outcome, done_file, watch)
    assert_predicate outcome.status, :success?
    assert outcome.output_truncated
    assert_path_exists done_file, 'check did not reach its end marker'
    refute_predicate writer_for(watch), :alive?, 'stalled writer thread outlived normal completion'
  end

  def assert_priority_over_stderr(output, sink)
    assert_includes output, Shaka::Evidence::OutputSink::TRUNCATED_NOTICE
    assert_operator output.index('shaka: priority-limitation'), :<, output.index('STDERR_FINAL_ERROR')
    assert_predicate sink, :truncated?
  end

  def writer_for(watch) = watch.instance_variable_get(:@sink).instance_variable_get(:@writer)

  def with_flooding_watch(root, tree:)
    Dir.mktmpdir('shaka-stalled-pid-') do |dir|
      pid_file = File.join(dir, 'pid')
      run_watch_streaming([RbConfig.ruby, '-e', FLOOD_SCRIPT, pid_file], root:, tree:) do |read_end, runner, watch|
        assert_includes read_until(read_end, ['ready']), 'ready'
        sleep 0.3
        yield runner, Integer(File.read(pid_file)), watch
      ensure
        stop_runner(runner)
      end
    end
  end
end
