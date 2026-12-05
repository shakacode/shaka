# frozen_string_literal: true

# Issue 799: list one real PATH directory per child, then force GC, to find the directory whose
# listing corrupts the heap. Also prints the reparse points in each PATH directory.
require 'etc'
require 'json'
require_relative 'probe'

puts RUBY_DESCRIPTION
root = File.expand_path('../../..', __dir__)
probe = SegvProbe.new(root, seconds: Integer(ARGV.fetch(0, '2400')), arms: [], workers: Etc.nprocessors)
probe.send(:save_listing)
directories = JSON.parse(File.read(probe.instance_variable_get(:@listing))).keys
directories.each_with_index { |directory, index| puts format('dir %02d %s', index, directory) }
script = <<~PS
  foreach ($d in $env:PATH.Split(';')) {
    if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
    $items = Get-ChildItem -Force -LiteralPath $d -ErrorAction SilentlyContinue | Where-Object { $_.Attributes -match 'ReparsePoint' }
    $groups = $items | Group-Object { $_.LinkType }
    foreach ($g in $groups) { 'reparse {0} linktype={1} count={2} first={3}' -f $d, $g.Name, $g.Count, $g.Group[0].Name }
    $first = $items | Select-Object -First 3
    foreach ($f in $first) { $tag = (fsutil reparsepoint query $f.FullName | Select-String 'Reparse Tag Value') ; '  tag {0} {1}' -f $f.FullName, $tag }
  }
PS
system('powershell.exe', '-NoProfile', '-Command', script)
arms = [['churn_only', 0]] + directories.each_index.map { |index| ['one_dir', index] }
probe.instance_variable_set(:@arms, arms)
probe.call
