# frozen_string_literal: true

# One probe child for issue 799: exercises one arm, then exits 0. A segfault ends it with SIGSEGV.
$LOAD_PATH.unshift File.expand_path('../../../skills/shaka/lib', __dir__)
require 'tmpdir'
require 'open3'

arm = ARGV.fetch(0)
iterations = Integer(ARGV.fetch(1))
windows_apps = File.join(ENV.fetch('LOCALAPPDATA', ''), 'Microsoft', 'WindowsApps').tr('\\', '/').downcase

def entries = ENV.fetch('PATH').split(File::PATH_SEPARATOR, -1)

def raw_scan(list, realpath: true)
  list.each do |entry|
    directory = File.expand_path(entry.empty? ? '.' : entry)
    next unless File.directory?(directory)

    real = File.realpath(directory)
    begin
      Dir.children(real).each do |name|
        path = File.join(real, name)
        next unless File.symlink?(path) && realpath

        begin
          File.realpath(path)
        rescue SystemCallError
          nil
        end
      end
    rescue SystemCallError
      nil
    end
  end
end

def guard(iterations)
  require 'shaka/local_review/path_guard'
  Dir.mktmpdir do |root|
    Dir.chdir(root) do
      iterations.times { Shaka::LocalReviewPathGuard.safe_path(ENV.fetch('PATH'), candidate_root: root, drop_candidate: true) }
    end
  end
end

without = ->(list) { list.reject { |entry| entry.tr('\\', '/').downcase.chomp('/') == windows_apps } }
only = ->(list) { list.select { |entry| entry.tr('\\', '/').downcase.chomp('/') == windows_apps } }

def listing = JSON.parse(File.read(ENV.fetch('SEGV_LISTING')))

def replay(listing)
  listing.each do |directory, names|
    copies = names.map { |name| name.dup.force_encoding(Encoding::UTF_8) }
    copies.each { |name| File.join(directory, name) }
  end
end

def lstat_only(listing)
  listing.each { |directory, names| names.each { |name| File.symlink?(File.join(directory, name)) } }
end

def list_only(list)
  list.each do |entry|
    directory = File.expand_path(entry.empty? ? '.' : entry)
    Dir.children(directory) if File.directory?(directory)
  rescue SystemCallError
    nil
  end
end

require 'json'
def churn
  3.times do
    Array.new(60_000) { |index| "c#{index}" }
    GC.start
  end
end

case arm
when 'one_dir'
  directory = listing.keys.fetch(iterations)
  begin
    Dir.children(directory)
  rescue SystemCallError
    nil
  end
  churn
when 'churn_only' then churn
when 'list_trace'
  $stdout.sync = true
  listing.each_key do |directory|
    $stdout.write("#{directory}\t#{GC.count}\n")
    Dir.children(directory)
  rescue SystemCallError
    nil
  end
when 'list_synth'
  root = ENV.fetch('SEGV_SYNTH')
  iterations.times { Dir.children(root).each { |name| Dir.children(File.join(root, name)) } }
when 'replay' then (data = listing) && iterations.times { replay(data) }
when 'lstat_only' then (data = listing) && iterations.times { lstat_only(data) }
when 'list_only' then iterations.times { list_only(entries) }
when 'guard' then guard(iterations)
when 'guard_no_windowsapps'
  ENV['PATH'] = without.call(entries).join(File::PATH_SEPARATOR)
  guard(iterations)
when 'guard_windowsapps_only'
  ENV['PATH'] = only.call(entries).join(File::PATH_SEPARATOR)
  guard(iterations)
when 'raw' then iterations.times { raw_scan(entries) }
when 'raw_symlink_only' then iterations.times { raw_scan(entries, realpath: false) }
when 'raw_no_windowsapps' then iterations.times { raw_scan(without.call(entries)) }
when 'raw_windowsapps_only' then iterations.times { raw_scan(only.call(entries)) }
when 'gcstress_windowsapps'
  GC.stress = true
  iterations.times { raw_scan(only.call(entries)) }
when 'gcstress_first_dirs'
  list = without.call(entries).first(4)
  GC.stress = true
  iterations.times { raw_scan(list) }
when 'thread'
  _in, _out, _err, waiter = Open3.popen3('cmd.exe', '/c', 'ping -n 120 127.0.0.1 >NUL')
  iterations.times { raw_scan(entries) }
  Process.kill(:KILL, waiter.pid) rescue nil
when 'fiddle'
  require 'shaka/doctor/windows_job'
  iterations.times do
    pid = Process.spawn('cmd.exe', '/c', 'exit 0')
    job = Shaka::Doctor::WindowsJob.adopt(pid)
    Process.wait(pid)
    job&.terminate
    raw_scan(entries)
  end
when 'fiddle_only'
  require 'shaka/doctor/windows_job'
  (iterations * 20).times do
    pid = Process.spawn('cmd.exe', '/c', 'exit 0')
    job = Shaka::Doctor::WindowsJob.adopt(pid)
    Process.wait(pid)
    job&.terminate
    Array.new(2000) { |index| "s#{index}" * 3 } # allocate so corruption is noticed
  end
else abort "unknown arm #{arm}"
end
