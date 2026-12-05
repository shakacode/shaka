# frozen_string_literal: true

require 'rbconfig'
require 'tmpdir'

# Issue 799 probe: runs each arm's child round-robin until the time budget ends, counts
# children that died by signal, and prints the full stderr of the first crashes per arm.
class SegvProbe
  ARMS = [['raw', 8], ['replay', 8], ['list_only', 8], ['lstat_only', 8], ['raw', 1], ['raw', 32]].freeze
  CHILD_SECONDS = 240

  def initialize(root, seconds:, arms: ARMS, workers: 4, control: false)
    @root = root
    @arms = arms
    @workers = workers
    @control = control
    @lock = Mutex.new
    @deadline = now + seconds
    @last_lines = Hash.new(0)
    @stats = Hash.new { |hash, key| hash[key] = { runs: 0, signaled: 0, failed: 0, seconds: 0.0, shown: 0 } }
  end

  def call
    inventory
    save_listing
    build_synthetic
    queue = Queue.new
    threads = Array.new(@workers) do |worker|
      Thread.new do
        index = worker
        while now < @deadline
          arm, iterations = @arms[index % @arms.size]
          index += 1
          run_arm(arm, iterations)
        end
      end
    end
    reporter = Thread.new { loop { sleep 300; @lock.synchronize { report('progress') } } }
    threads.each(&:join)
    reporter.kill
    report('FINAL')
    queue.close
  end

  # Plain empty files named like the PATH listing, one directory per PATH directory.
  def build_synthetic
    require 'json'
    @synthetic = File.join(Dir.tmpdir, 'segv-synth')
    return if Dir.exist?(@synthetic)

    JSON.parse(File.read(@listing)).each_with_index do |(_directory, names), index|
      directory = File.join(@synthetic, format('d%02d', index))
      Dir.mkdir(File.dirname(directory)) unless Dir.exist?(File.dirname(directory))
      Dir.mkdir(directory)
      names.each do |name|
        File.write(File.join(directory, name), '')
      rescue SystemCallError
        nil
      end
    end
    puts "synthetic: #{Dir.children(@synthetic).size} directories"
  end

  def save_listing
    return if @listing
    require 'json'
    listing = {}
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).each do |entry|
      next if entry.empty? || !File.directory?(entry)

      listing[File.realpath(entry)] = Dir.children(entry)
    rescue SystemCallError
      nil
    end
    @listing = File.join(Dir.tmpdir, 'segv-listing.json')
    File.write(@listing, JSON.generate(listing))
    puts "listing: #{listing.size} directories, #{listing.values.sum(&:size)} names"
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def inventory
    puts "PATH entries: #{ENV.fetch('PATH').split(File::PATH_SEPARATOR).size}"
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).each do |entry|
      next unless File.directory?(entry)

      names = Dir.children(entry)
      links = names.count { |name| File.symlink?(File.join(entry, name)) }
      puts format('  %-90s children=%5d symlinks=%d', entry, names.size, links)
    rescue SystemCallError => e
      puts "  #{entry} #{e.class}"
    end
    script = <<~PS
      $d = Join-Path $env:LOCALAPPDATA 'Microsoft\\WindowsApps'
      Get-ChildItem -Force -LiteralPath $d | Select-Object -First 15 | ForEach-Object { '{0} attrs={1} linktype={2}' -f $_.Name, $_.Attributes, $_.LinkType }
      $first = Get-ChildItem -Force -LiteralPath $d -Filter *.exe | Select-Object -First 1
      if ($first) { fsutil reparsepoint query $first.FullName | Select-Object -First 4 }
    PS
    system('powershell.exe', '-NoProfile', '-Command', script)
  end

  def run_arm(arm, iterations)
    command = if arm == 'control_test'
                [RbConfig.ruby, '-rbundler/setup', '-Itest', 'test/cli_description_risk_test.rb', '-n', '/not_rated_yet/']
              else
                [RbConfig.ruby, File.join(__dir__, 'child.rb'), arm, iterations.to_s]
              end
    Dir.mktmpdir('segv-') do |dir|
      out = File.join(dir, 'out.txt')
      err = File.join(dir, 'err.txt')
      started = now
      env = { 'SEGV_LISTING' => @listing, 'SEGV_SYNTH' => @synthetic }
      env['BUNDLE_GEMFILE'] = File.join(@root, 'Gemfile') if arm == 'control_test'
      pid = Process.spawn(env, *command, chdir: @root, out: out, err: err)
      status = wait(pid)
      text = "#{File.read(out)}\n#{File.read(err)}"
      crashed = status.nil? || status.signaled? || text.include?('[BUG]')
      @lock.synchronize do
        stats = @stats["#{arm} x#{iterations}"]
        stats[:runs] += 1
        stats[:seconds] += now - started
        stats[:signaled] += 1 if crashed
        stats[:failed] += 1 if !crashed && !status.success?
        if crashed && arm == 'list_trace'
          last = File.read(out).lines.last.to_s.strip
          @last_lines[last] += 1
        end
        show(arm, status, text, stats) if crashed || (!status.success? && stats[:failed] <= 1)
      end
    end
  end

  def wait(pid)
    limit = now + CHILD_SECONDS
    loop do
      done = Process.wait2(pid, Process::WNOHANG)
      return done.last if done
      if now > limit
        Process.kill(:KILL, pid) rescue nil
        Process.wait(pid) rescue nil
        return nil
      end
      sleep 0.2
    end
  end

  def show(arm, status, text, stats)
    stats[:shown] += 1
    return if stats[:shown] > 2

    puts "---- #{arm} child #{stats[:runs]}: #{status.inspect}"
    lines = text.lines
    bug = lines.index { |line| line.include?('[BUG]') } || 0
    trace = lines.index { |line| line.include?('C level backtrace') }
    puts lines[bug, 3].join
    puts lines[trace, 22].join if trace
    puts '---- end'
  end

  def report(label)
    puts "== #{label}"
    @last_lines.sort_by { |_line, count| -count }.first(12).each { |line, count| puts "  last line before crash x#{count}: #{line}" }
    @stats.each do |arm, s|
      puts format('  %-18s runs=%4d crashed=%3d other_failures=%3d avg=%.1fs', arm, s[:runs], s[:signaled], s[:failed],
                  s[:seconds] / [s[:runs], 1].max)
    end
  end
end
