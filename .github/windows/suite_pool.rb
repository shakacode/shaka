# frozen_string_literal: true

require_relative 'suite_slot'

# Runs each suite file in its own process. One file that cannot load, or that
# does not exit, is recorded and the rest still run.
class WindowsSuitePool
  MAX_STOP_ATTEMPTS = 2
  STOP_GRACE_SECONDS = 5

  def initialize(session, workers:, seconds:)
    @session = session
    @workers = workers
    @seconds = seconds
    @ok = true
    @stop = false
    @unstopped = 0
    @queue = []
    @active = []
  end

  def run(files)
    @queue = files.map.with_index(1) { |file, index| { file:, index:, total: files.size } }
    pump until @queue.empty? && @active.empty?
    @ok
  ensure
    cleanup_active
  end

  private

  def pump
    start_next while room?
    ready = @active.reject { |run| busy?(run) }
    ready.each do |run|
      @active.delete(run)
      finish(run)
    end
    sleep 0.2 if @active.any?
  end

  def room? = !@stop && (@active.size + @unstopped) < @workers && @queue.any?

  def start_next
    item = @queue.shift
    puts "suite #{item[:index]}/#{item[:total]} #{item[:file]}"
    @active << WindowsSuiteSlot.open(@session, item[:file], clock + @seconds)
  rescue SystemCallError => e
    @ok = false
    puts "FAIL #{item[:file]}: #{e.class}: #{e.message}"
  end

  def busy?(run)
    return false if run.finished?
    return true if !run.expired && clock < run.deadline

    expire(run)
    !run.exited?(@session) && run.stop_attempts < MAX_STOP_ATTEMPTS
  end

  def expire(run) = run.stop(@session, grace_seconds: stop_grace_seconds) { clock }

  def finish(run)
    classify(run, run.read_log)
    mark_unstopped(run) unless run.exited?(@session)
  ensure
    run.cleanup(@session)
  end

  def cleanup_active
    @active.each do |run|
      expire(run) while !run.exited?(@session) && run.stop_attempts < MAX_STOP_ATTEMPTS
      mark_unstopped(run) unless run.exited?(@session)
      run.cleanup(@session)
    end
    @active.clear
  end

  def mark_unstopped(run)
    @unstopped += 1
    gap(run.file, "failed to stop worker pid=#{run.pid}; kept cache #{run.templates}", nil)
    return unless @unstopped >= @workers

    @stop = true
    @queue.clear
  end

  def classify(run, output)
    return gap(run.file, "still running after #{@seconds}s", output) if run.expired
    return puts("PASS #{run.file}") if run.status&.success?
    return stop_for_git(output) if output.include?('git executable not found')

    gap_failure(run.file, output)
  end

  def stop_for_git(output)
    puts output
    @stop = true
    @queue.clear
    gap('test/test_helper.rb', 'git executable not found; pull request 748 looks up git.exe', nil)
  end

  def gap_failure(file, output)
    puts output
    @ok = false
    puts "FAIL #{file}"
  end

  def gap(file, reason, output)
    puts output if output
    @ok = false
    puts "WINDOWS suite gap: #{file} - #{reason}"
  end

  def stop_grace_seconds = STOP_GRACE_SECONDS

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
