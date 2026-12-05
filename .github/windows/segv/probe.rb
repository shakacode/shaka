# frozen_string_literal: true

require 'rbconfig'
require 'tmpdir'

# Issue 799 probe: runs each arm's child round-robin until the time budget ends, counts
# children that died by signal, and prints the full stderr of the first crashes per arm.
class SegvProbe
  ARMS = {
    'control_test' => nil,
    'guard' => 8, 'guard_no_windowsapps' => 8, 'guard_windowsapps_only' => 200,
    'raw' => 8, 'raw_symlink_only' => 8, 'raw_no_windowsapps' => 8, 'raw_windowsapps_only' => 200,
    'gcstress_windowsapps' => 1, 'gcstress_first_dirs' => 1, 'thread' => 8, 'fiddle' => 8, 'fiddle_only' => 5
  }.freeze
  CHILD_SECONDS = 240

  def initialize(root, seconds:)
    @root = root
    @deadline = now + seconds
    @stats = Hash.new { |hash, key| hash[key] = { runs: 0, signaled: 0, failed: 0, seconds: 0.0, shown: 0 } }
  end

  def call
    inventory
    round = 0
    while now < @deadline
      round += 1
      ARMS.each { |arm, iterations| run_arm(arm, iterations) if now < @deadline }
      report("after round #{round}")
    end
    report('FINAL')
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
      pid = Process.spawn({ 'BUNDLE_GEMFILE' => File.join(@root, 'Gemfile') }, *command, chdir: @root, out: out, err: err)
      status = wait(pid)
      stats = @stats[arm]
      stats[:runs] += 1
      stats[:seconds] += now - started
      text = "#{File.read(out)}\n#{File.read(err)}"
      crashed = status.nil? || status.signaled? || text.include?('[BUG]')
      stats[:signaled] += 1 if crashed
      stats[:failed] += 1 if !crashed && !status.success?
      show(arm, status, text, stats) if crashed || (!status.success? && stats[:failed] <= 1)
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
    puts text.lines.first(400).join
    puts '---- end'
  end

  def report(label)
    puts "== #{label}"
    @stats.each do |arm, s|
      puts format('  %-24s runs=%4d crashed=%3d other_failures=%3d avg=%.1fs', arm, s[:runs], s[:signaled], s[:failed],
                  s[:seconds] / [s[:runs], 1].max)
    end
  end
end
