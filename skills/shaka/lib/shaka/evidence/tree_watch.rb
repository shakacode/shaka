# frozen_string_literal: true

require 'open3'
require_relative '../error'
require_relative '../executable_file'
require_relative '../local_review/process'
require_relative 'candidate_tree'
require_relative 'windows_check'

module Shaka
  module Evidence
    # Streams check output onto standard error through bounded per-stream buffers and one writer thread.
    # Once a stream's buffer fills, its oldest chunks drop with one truncation notice so a stalled stderr
    # pipe cannot stall the check or let stdout evict stderr diagnostics, while notices keep priority.
    class OutputSink
      CHUNK_SIZE = 8192
      LANE_LIMIT = 256 * 1024
      KILL_WAIT_SECONDS = 1
      TRUNCATED_NOTICE = "shaka: check output truncated\n"

      def initialize(io)
        @io = io
        @closing = false
        @lost = false
        @lanes = { err: ''.b, out: ''.b }
        @notices = []
        @lock = Mutex.new
        @ready = ConditionVariable.new
        # Explicit :immediate prevents inheriting a caller's deferred-interrupt mask, so #kill works.
        @writer = Thread.new { Thread.handle_interrupt(Object => :immediate) { drain_queue } }
      end

      def warn(message) = publish { @notices << message }

      # Keep draining the child even when the destination breaks.
      def copy(stream, lane: :out)
        loop { enqueue(stream.readpartial(CHUNK_SIZE), lane) }
      rescue EOFError
        nil
      rescue IOError, SystemCallError
        truncate
        stream.close unless stream.closed?
      end

      def truncate = publish { record_loss }

      def truncated? = @lock.synchronize { @lost }

      # Flushes queued output up to TIMEOUT seconds, then terminates a still-blocked writer.
      # Killing mid-write may cut the in-flight chunk; any loss is recorded in #truncated?.
      def close(timeout:)
        @writer.join(timeout) if begin_close
      ensure
        abort_writer if @writer.alive?
      end

      private

      # Admission and the writer's last empty check share the same lock.
      def publish
        @lock.synchronize do
          if @closing
            @lost = true
            return false
          end

          yield
          @ready.signal
        end
      end

      def enqueue(chunk, lane)
        publish do
          buffer = @lanes.fetch(lane)
          buffer << chunk.b
          next if buffer.bytesize <= LANE_LIMIT

          # Drop a block at a time so tiny reads do not move the entire buffer per byte.
          buffer.slice!(0, CHUNK_SIZE)
          record_loss
        end
      end

      def record_loss
        @notices << TRUNCATED_NOTICE unless @lost
        @lost = true
      end

      def begin_close
        Thread.handle_interrupt(Object => :never) do
          @lock.synchronize do
            next if @closing

            @closing = true
            @ready.signal
          end
        end
      end

      def abort_writer
        Thread.handle_interrupt(Object => :never) do
          disable_queues
          @writer.kill
        end
        @writer.join(KILL_WAIT_SECONDS)
      end

      def disable_queues
        @lock.synchronize do
          @lost = true
          @closing = true
          @lanes.each_value(&:clear)
          @notices.clear
        end
      end

      def drain_queue
        while (chunk = next_chunk)
          @io.write(chunk)
          @io.flush
        end
      rescue IOError, SystemCallError
        disable_queues
      end

      def next_chunk
        @lock.synchronize do
          loop do
            chunk = shift_available
            return chunk if chunk
            return nil if @closing

            @ready.wait(@lock)
          end
        end
      end

      def shift_available
        return @notices.shift unless @notices.empty?

        @lanes.each_value.find { |buffer| !buffer.empty? }&.slice!(0, CHUNK_SIZE)
      end
    end

    # Runs a check in its own process group, or on Windows through WindowsCheck, and recaptures the
    # candidate tree while it runs.
    # An edit to the checkout voids the result anyway, so the check stops within one interval
    # plus a capture instead of finishing first. Only the check's own group is signaled.
    # An edit undone before the next capture is not seen, as the comparison after the check
    # never saw one either.
    class TreeWatch
      MESSAGE = 'worktree changed mid-run'
      # Seconds between captures. One capture took about 2 seconds on this repository under heavy
      # load, so an edit stops the check well within a minute.
      DEFAULT_INTERVAL = 15
      DRAIN_SECONDS = 2
      Outcome = Data.define(:status, :changed_tree, :limitation, :output_truncated) do
        def initialize(status:, changed_tree:, limitation: nil, output_truncated: false) = super

        def stopped? = !changed_tree.nil?

        # Result fields that say why the check did not finish, and what the stop could not cover.
        def stop_fields
          return {} unless stopped?

          { 'stop_reason' => MESSAGE, 'stop_limitation' => limitation }.compact
        end

        def output_fields = output_truncated ? { 'output_truncated' => true } : {}
      end

      class << self
        attr_accessor :interval
      end
      self.interval = DEFAULT_INTERVAL

      def initialize(command, root:, tree:, interval: self.class.interval, windows: ExecutableFile.windows?)
        @command = command
        @root = root
        @tree = tree
        @interval = interval
        @windows = windows
      end

      # Streams the check's output and errors to standard error while it runs.
      # An interrupt waits until the sink is assigned, so the ensure always closes its writer.
      def run(stderr: $stderr)
        @stderr = stderr
        Thread.handle_interrupt(Object => :never) { @sink = OutputSink.new(stderr) }
        @windows ? run_windows : run_posix
      ensure
        @sink&.close(timeout: DRAIN_SECONDS)
      end

      private

      def run_posix
        Open3.popen3(*@command, chdir: @root, pgroup: true) do |input, output, error, waiter|
          input.close
          outcome(waiter, start_readers(output, error))
        ensure
          # An interrupted helper would otherwise leave the check running in its separate group.
          stop(waiter) if waiter&.alive?
        end
      end

      # An interrupted helper ends the check and its job, even after the leader exited, and reports what
      # it could not end; a finished check keeps what it left running.
      # An interrupt waits until the check is assigned, so the ensure always sees what was started.
      def run_windows
        Thread.handle_interrupt(Object => :never) { @check = WindowsCheck.new(@command, root: @root) }
        outcome(@check.waiter, start_readers(@check.output, @check.error)).tap { @finished = true }
      ensure
        begin
          stop_windows if @check && !@finished && !@stopped
        ensure
          # A second interrupt delivered after the stop still closes the pipes.
          @check&.close(finished: @finished)
        end
      end

      def outcome(waiter, readers)
        changed = watch(waiter, readers)
        drain_output(readers, changed)
        Outcome.new(status: status(waiter, changed), changed_tree: changed, limitation: @limitation,
                    output_truncated: @sink.truncated?)
      end

      def drain_output(readers, changed)
        return readers.each(&:join).tap { @sink.close(timeout: DRAIN_SECONDS) } unless changed

        deadline = clock + DRAIN_SECONDS
        # A descendant that left the group can keep a pipe open after the stop, so a stopped
        # check's output is whatever arrived shortly after it.
        @sink.truncate unless LocalReviewProcess.join_before_deadline(readers, deadline)
        @sink.close(timeout: [deadline - clock, 0.2].max)
      end

      def start_readers(output, error)
        [Thread.new { @sink.copy(output, lane: :out) }, Thread.new { @sink.copy(error, lane: :err) }]
      end

      # A Windows leader that outlived its stop has no status yet, and waiting for it would hold the
      # stopped run open; its limitation already reports that it may still be running.
      def status(waiter, changed) = @windows && changed && waiter.alive? ? nil : waiter.value

      # A descendant can hold the output open after the leader exits, so the watch lasts until
      # the output closes too.
      def watch(waiter, readers)
        until LocalReviewProcess.join_before_deadline([waiter, *readers], clock + @interval)
          current = capture
          return stop(waiter, current) if current && current != @tree
        end
        nil
      end

      # A file can vanish while Git stages it, or the capture can fail. The next capture, or the
      # comparison after the check, decides instead.
      def capture
        CandidateTree.capture(root: @root)
      rescue Error, SystemCallError
        nil
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # TERM, then KILL for members that outlive their leader. A lasting macOS denial of the KILL
      # leaves the result to report the stop anyway.
      def stop(waiter, tree = nil)
        @sink&.warn("shaka: #{MESSAGE}; stopping the check\n") if tree
        @windows ? stop_windows : LocalReviewProcess.terminate(waiter)
        tree
      rescue Errno::EPERM
        tree
      end

      # An interrupt during close can leave the original writer gone before Windows reports
      # survivors. Give that warning its own bounded attempt, never a synchronous stderr write.
      def report_limitation
        message = "shaka: #{@limitation}\n"
        return if @sink.warn(message)

        warning = OutputSink.new(@stderr)
        warning.warn(message)
        warning.close(timeout: 0.2)
      end

      # An interrupt waits for the bounded stop and its report, so it cannot leave the leader half
      # stopped or the limitation unsaid.
      def stop_windows
        Thread.handle_interrupt(Object => :never) do
          @stopped = true
          @limitation = @check.stop
          report_limitation if @limitation
        end
      end
    end
  end
end
