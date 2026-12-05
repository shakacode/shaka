# frozen_string_literal: true

# Issue 799 confirmation: links made by mklink (CreateSymbolicLinkW stores the substitute name first).
# For each target length, show GC and malloc counters around one Dir.children, File.readlink's
# answer, and the crash rate of children that list the directory then force GC.
require 'etc'
require 'fileutils'
require 'json'
require 'tmpdir'
require_relative 'probe'

puts RUBY_DESCRIPTION
base = File.join(ENV.fetch('RUNNER_TEMP', Dir.tmpdir), 'mk').tr('/', '\\')
FileUtils.rm_rf(base)
directories = []
[30, 45, 50, 63, 90, 98, 99, 100, 120].each do |length|
  directory = "#{base}\\l#{length}"
  FileUtils.mkdir_p(directory)
  prefix = "#{base}\\t\\"
  target = prefix + ('x' * (length - prefix.length - 4)) + '.exe'
  FileUtils.mkdir_p(File.dirname(target))
  File.write(target, '')
  system('cmd.exe', '/c', 'mklink', "#{directory}\\link.exe", target, out: File::NULL)
  directories << directory.tr('\\', '/')
end
check = <<~'R'
  dir = ARGV[0]
  link = File.join(dir, 'link.exe')
  before = [GC.count, GC.stat(:malloc_increase_bytes), GC.stat(:oldmalloc_increase_bytes)]
  Dir.children(dir)
  after = [GC.count, GC.stat(:malloc_increase_bytes), GC.stat(:oldmalloc_increase_bytes)]
  target = begin; File.readlink(link); rescue => e; e.class.to_s; end
  printf("%-40s gc %d->%d malloc_increase %d->%d oldmalloc %d->%d readlink=%s (%d chars)\n",
         dir[-12..], before[0], after[0], before[1], after[1], before[2], after[2], target.inspect, target.length)
R
directories.each do |directory|
  system(RbConfig.ruby, '-e', check, directory)
  system('powershell.exe', '-NoProfile', '-Command', "fsutil reparsepoint query '#{directory}/link.exe' | Select-Object -First 4")
end
listing = File.join(Dir.tmpdir, 'segv-confirm-listing.json')
File.write(listing, JSON.generate(directories.to_h { |directory| [directory, []] }))
directories.each_with_index { |directory, index| puts format('dir %02d %s', index, directory) }
probe = SegvProbe.new(File.expand_path('../../..', __dir__), seconds: Integer(ARGV.fetch(0, '900')),
                      arms: directories.each_index.map { |index| ['one_dir', index] }, workers: Etc.nprocessors)
probe.instance_variable_set(:@listing, listing)
probe.call
