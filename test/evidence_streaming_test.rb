# frozen_string_literal: true

require 'io/wait'
require 'stringio'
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

  def test_interrupt_after_windows_drain_still_reports_stop_limitation
    skip 'requires the no-job fallback' if Shaka::ExecutableFile.windows?

    output = StringIO.new
    watch = Shaka::Evidence::TreeWatch.new([RbConfig.ruby, '-e', 'exit'], root: Dir.pwd, tree: nil, windows: true)
    watch.define_singleton_method(:drain_output) { |*args| super(*args).tap { raise Interrupt } }
    assert_raises(Interrupt) { watch.run(stderr: output) }
    assert_includes output.string, Shaka::Evidence::WindowsCheck::LIMITATION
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

# Hold the first write until every short read has reached the sink, independent of pipe capacity.
module StalledWriter
  def stall_writer(entered, release)
    @output.define_singleton_method(:write) do |bytes|
      entered << true
      release.pop
      super(bytes)
    end
    @sink.warn('')
  end

  def while_stalled
    entered = Queue.new
    release = Queue.new
    stall_writer(entered, release)
    assert entered.pop(timeout: 5)
    yield release
  ensure
    release.close
    @sink.close(timeout: 5)
  end
end

class EvidenceOutputSinkTest < Minitest::Test
  include StalledWriter

  def setup
    @output = StringIO.new
    @sink = Shaka::Evidence::OutputSink.new(@output)
  end

  def teardown
    @sink.close(timeout: 2)
  end

  def test_short_reads_preserve_the_first_diagnostic
    chunks = ['diagnostic'.ljust(100)] + Array.new(32, 'x' * 100)
    while_stalled { chunks.each { |chunk| @sink.copy(StringIO.new(chunk), lane: :err) } }

    refute_predicate @sink, :truncated?
    assert_equal chunks.join, @output.string
  end

  def test_only_overflowing_stream_drops_bytes_and_warns_once
    limit = 256 * 1024
    while_stalled do
      @sink.copy(StringIO.new('e' * limit), lane: :err)
      @sink.copy(StringIO.new('x' * limit))
      refute_predicate @sink, :truncated?
      @sink.copy(StringIO.new("#{'y' * 16_384}overflow"))
      assert_predicate @sink, :truncated?
    end
    assert_overflow_output(limit)
  end

  def test_overflow_preserves_text_boundaries_and_cannot_mask_a_later_read_error
    bytes = "#{'x' * 8191}é#{'z' * ((256 * 1024) - 8192)}"
    while_stalled do
      @sink.copy(StringIO.new(bytes.b))
      @sink.copy(StringIO.new.tap(&:close_read), lane: :err)
    end
    text = @output.string.force_encoding('UTF-8')
    assert_predicate text, :valid_encoding?
    assert_includes text, Shaka::Evidence::OutputSink::TRUNCATED_NOTICE
    assert_includes text, 'read failed'
  end

  def test_stderr_backlog_cannot_starve_stdout_progress
    while_stalled do
      @sink.copy(StringIO.new('e' * (256 * 1024)), lane: :err)
      @sink.copy(StringIO.new('progress'))
    end
    assert_operator @output.string.index('progress'), :<=, 8192
    refute_predicate @sink, :truncated?
  end

  def test_an_interrupt_during_close_preserves_a_queued_stop_warning
    while_stalled do |release|
      @sink.warn(Shaka::Evidence::WindowsCheck::LIMITATION)
      interrupt_close(release)
    end
    assert_includes @output.string, Shaka::Evidence::WindowsCheck::LIMITATION
  end

  def test_late_copy_reports_loss_after_clean_close
    @sink.close(timeout: 2)
    refute_predicate @sink, :truncated?
    @sink.copy(StringIO.new('late diagnostic'))
    assert_predicate @sink, :truncated?
  end

  def test_late_warning_reports_loss_after_clean_close
    @sink.close(timeout: 2)
    refute @sink.warn("late warning\n")
    assert_predicate @sink, :truncated?
  end

  def test_closing_a_timed_out_reader_reports_only_the_deadline
    @sink.drain_timed_out
    @sink.copy(StringIO.new.tap(&:close_read))
    @sink.close(timeout: 2)
    assert_predicate @sink, :truncated?
    assert_equal "shaka: check output truncated: drain timed out\n", @output.string
  end

  def test_read_error_reports_loss_but_eof_does_not
    @sink.copy(StringIO.new('ok'))
    refute_predicate @sink, :truncated?
    IO.pipe do |reader, _writer|
      reader.define_singleton_method(:readpartial) { |_| raise Errno::EIO }
      @sink.copy(reader)
      assert_predicate reader, :closed?, 'a child could block forever writing to an undrained pipe'
    end
    @sink.close(timeout: 2)
    assert_predicate @sink, :truncated?
    assert_includes @output.string, 'output truncated: read failed'
  end

  private

  def assert_overflow_output(limit)
    assert_equal 1, @output.string.scan(Shaka::Evidence::OutputSink::TRUNCATED_NOTICE).size
    payload = @output.string.delete_prefix(Shaka::Evidence::OutputSink::TRUNCATED_NOTICE)
    assert_equal limit, payload.delete_suffix('overflow').count('e')
    assert @output.string.end_with?('overflow')
    assert_operator payload.bytesize, :<=, 2 * limit
  end

  def interrupt_close(release)
    @sink.define_singleton_method(:begin_close) do
      super().tap do
        next if release.closed?

        Thread.current.raise(Interrupt)
        release.close
      end
    end
    assert_raises(Interrupt) { @sink.close(timeout: 5) }
  end
end

# The writer can switch pipes between any two reads, including in the middle of a character.
class EvidenceEncodingTest < Minitest::Test
  def test_stream_switch_does_not_split_a_utf8_character
    output = StringIO.new
    writes = observe_writes(output)
    sink = Shaka::Evidence::OutputSink.new(output)
    interleave_bytes(sink, writes)
    sink.close(timeout: 2)
    assert_equal 'progresserroré'.b, output.string.b
    refute_predicate sink, :truncated?
  ensure
    sink&.close(timeout: 2)
  end

  def test_binary_suffix_flushes_unchanged_at_close
    output = StringIO.new
    sink = Shaka::Evidence::OutputSink.new(output)
    bytes = "\xFF\xF0\x9F\x98".b
    sink.copy(StringIO.new(bytes))
    sink.close(timeout: 2)
    assert_equal bytes, output.string.b
  end

  private

  def observe_writes(output)
    writes = Queue.new
    output.define_singleton_method(:write) { |bytes| super(bytes).tap { writes << bytes } }
    writes
  end

  def interleave_bytes(sink, writes)
    sink.copy(StringIO.new("progress\xC3".b))
    assert_equal 'progress', writes.pop(timeout: 5)
    sink.copy(StringIO.new('error'), lane: :err)
    assert_equal 'error', writes.pop(timeout: 5)
    sink.copy(StringIO.new("\xA9".b))
  end
end

# Scale down both limits and use a delayed destination independent of the OS pipe size.
class EvidenceWriteProgressTest < Minitest::Test
  IDLE = 0.3
  LIMIT = 1.2
  PAYLOAD = "#{'x' * (24 * 8192)}LAST_LINE".freeze

  def test_slow_writes_keep_the_final_diagnostic
    elapsed = drain(0.025)
    assert_operator elapsed, :>, IDLE
    assert_equal PAYLOAD, @output.string
    refute_predicate @sink, :truncated?
  end

  def test_continuing_progress_stops_at_the_overall_limit
    elapsed = drain(0.09)
    assert_in_delta LIMIT, elapsed, 0.25
    refute_empty @output.string
    assert_predicate @sink, :truncated?
  end

  def test_stalled_writer_gets_one_idle_wait
    elapsed = drain(nil)
    assert_in_delta IDLE, elapsed, 0.15
    assert_predicate @sink, :truncated?
  end

  def test_sigint_interrupts_the_normal_exit_wait
    skip 'POSIX signal delivery' if Shaka::ExecutableFile.windows?

    output, error, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('../skills/shaka/lib', __dir__),
                                           '-rshaka/evidence/tree_watch', '-e', INTERRUPT_CHECK)
    assert_predicate status, :success?, error
    assert_equal 'interrupted', output.strip
  end

  # Deliver a real signal only to the isolated Ruby process, after the child and both readers finish.
  INTERRUPT_CHECK = <<~RUBY
    Signal.trap('INT', 'DEFAULT')
    destination = Object.new
    def destination.write(*) = sleep(5)
    watch = Shaka::Evidence::TreeWatch.new([RbConfig.ruby, '-e', 'warn "ready"'], root: Dir.pwd, tree: nil)
    watch.define_singleton_method(:outcome) do |*args|
      super(*args).tap do
        Thread.new do
          sleep 0.05
          @sent = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          Process.kill('INT', Process.pid)
        end
      end
    end
    begin
      watch.run(stderr: destination)
    rescue Interrupt
      abort 'writer still running' if watch.instance_variable_get(:@sink).instance_variable_get(:@writer).alive?
      abort 'deferred interrupt' if Process.clock_gettime(Process::CLOCK_MONOTONIC) - watch.instance_variable_get(:@sent) > 1
      puts 'interrupted'
    end
  RUBY

  private

  def delayed_output(delay)
    output = StringIO.new
    output.define_singleton_method(:write) do |bytes|
      delay ? sleep(delay) : sleep
      super(bytes)
    end
    output
  end

  def drain(delay)
    @output = delayed_output(delay)
    @sink = Shaka::Evidence::OutputSink.new(@output)
    @sink.copy(StringIO.new(PAYLOAD))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @sink.close(timeout: IDLE, limit: LIMIT)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  ensure
    @sink&.close(timeout: 0)
  end
end
