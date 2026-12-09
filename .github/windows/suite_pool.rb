# frozen_string_literal: true

require_relative 'suite_slot'

# Runs each suite file in its own process. One file that cannot load, or that
# does not exit, is recorded and the rest still run unless unstopped workers fill every slot.
class WindowsSuitePool
  MAX_STOP_ATTEMPTS = 2
  STOP_GRACE_SECONDS = 5

  def initialize(session, workers:, seconds:)
    @session = session
    @workers = workers
    @seconds = seconds
    @ok = true
    @stop = false
    @queue = []
    @active = []
    @unstopped = []
  end

  def run(files)
    @queue = files.map.with_index(1) { |file, index| { file:, index:, total: files.size } }
    pump until (@queue.empty? || @stop) && @active.empty?
    reap_unstopped
    @ok
  ensure
    cleanup_active
  end

  private

  def pump
    reap_unstopped
    start_next while room?
    @active.reject { |run| busy?(run) }.each { |run| finish(@active.delete(run)) }
    sleep 0.2 if @active.any?
  end

  def room? = !@stop && (@active.size + @unstopped.size) < @workers && @queue.any?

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
    track_unstopped(run) unless run.exited?(@session)
    classify(run, run.read_log)
  ensure
    cleanup_slot(run)
  end

  def cleanup_active
    reap_unstopped
    @active.each do |run|
      expire(run) while !run.exited?(@session) && run.stop_attempts < MAX_STOP_ATTEMPTS
      track_unstopped(run) unless run.exited?(@session)
      cleanup_slot(run)
    end
    @active.clear
  end

  def reap_unstopped
    @unstopped.reject! do |run|
      next false unless run.finished? || run.exited?(@session)

      cleanup_slot(run)
      true
    end
  end

  def cleanup_slot(run)
    exited = run.exited?(@session)
    return if run.cleanup(@session) || !exited

    gap(run.file, "failed to remove template cache #{run.templates}", nil)
  end

  def track_unstopped(run)
    reap_unstopped
    @unstopped << run
    gap(run.file, "failed to stop worker pid=#{run.pid}; kept cache #{run.templates}", nil)
    stop_queue if @unstopped.size >= @workers
  end

  def classify(run, output)
    return gap(run.file, "still running after #{@seconds}s", output) if run.expired
    return puts("PASS #{run.file}") if run.status&.success?
    return stop_for_git(output) if output.include?('git executable not found')

    puts output
    @ok = false
    puts "FAIL #{run.file}"
  end

  def stop_for_git(output)
    puts output
    stop_queue
    gap('test/test_helper.rb', 'git executable not found; pull request 748 looks up git.exe', nil)
  end

  def stop_queue
    @stop = true
    @queue.clear
  end

  def gap(file, reason, output)
    puts output if output
    @ok = false
    puts "WINDOWS suite gap: #{file} - #{reason}"
  end

  def stop_grace_seconds = STOP_GRACE_SECONDS
  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
