# frozen_string_literal: true

# Issue 799: the pipx_bin symlink is the only PATH entry whose listing corrupts the heap. Dump its
# reparse data, then list copies of it to find a portable reproduction.
require 'etc'
require 'json'
require 'fileutils'
require 'tmpdir'
require_relative 'probe'

puts RUBY_DESCRIPTION
original = 'C:/Program Files (x86)/pipx_bin'
python = 'C:/hostedtoolcache/windows/Python/3.12.10/x64'
script = <<~PS
  foreach ($p in @('#{original}/yamllint.exe', '#{python}/python3.exe')) {
    $i = Get-Item -Force -LiteralPath $p
    'item {0} linktype={1} target={2}' -f $i.FullName, $i.LinkType, ($i.Target -join ',')
    fsutil reparsepoint query $p
  }
PS
system('powershell.exe', '-NoProfile', '-Command', script)
target = File.readlink(File.join(original, 'yamllint.exe'))
puts "ruby readlink target: #{target.inspect} (#{target.length} chars)"
base = File.join(ENV.fetch('RUNNER_TEMP', Dir.tmpdir), 'pipx-copies')
FileUtils.rm_rf(base)
copies = {
  'ruby_same_target' => [File.join(base, 'ruby'), target],
  'ruby_same_target_long_dir' => [File.join(base, 'ruby-with-a-much-longer-directory-name-here'), target]
}
copies.each_value do |(directory, link_target)|
  FileUtils.mkdir_p(directory)
  File.symlink(link_target, File.join(directory, 'yamllint.exe'))
end
mklink_dir = File.join(base, 'mklink').tr('/', '\\')
FileUtils.mkdir_p(mklink_dir)
system('cmd.exe', '/c', 'mklink', "#{mklink_dir}\\yamllint.exe", target.tr('/', '\\'))
copy_dir = File.join(base, 'pycopy')
FileUtils.mkdir_p(copy_dir)
system('python', '-c', "import os,sys; os.symlink(sys.argv[1], sys.argv[2])", target, File.join(copy_dir, 'yamllint.exe'))
directories = [original, python, *copies.values.map(&:first), mklink_dir.tr('\\', '/'), copy_dir]
system('powershell.exe', '-NoProfile', '-Command',
       "fsutil reparsepoint query '#{File.join(mklink_dir, 'yamllint.exe')}'; fsutil reparsepoint query '#{File.join(copy_dir, 'yamllint.exe')}'")
listing = File.join(Dir.tmpdir, 'segv-pipx-listing.json')
File.write(listing, JSON.generate(directories.to_h { |directory| [directory, []] }))
directories.each_with_index { |directory, index| puts format('dir %02d %s', index, directory) }
probe = SegvProbe.new(File.expand_path('../../..', __dir__), seconds: Integer(ARGV.fetch(0, '1500')),
                      arms: [['churn_only', 0]] + directories.each_index.map { |index| ['one_dir', index] },
                      workers: Etc.nprocessors)
probe.instance_variable_set(:@listing, listing)
probe.call
