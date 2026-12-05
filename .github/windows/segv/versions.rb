# frozen_string_literal: true

# Issue 799: Shaka-free listing arms for the Ruby that runs this script, serial then parallel.
require 'etc'
require_relative 'probe'

puts RUBY_DESCRIPTION
root = File.expand_path('../../..', __dir__)
arms = [['list_only', 1], ['list_synth', 1], ['list_trace', 1], ['replay', 8]]
total = Integer(ARGV.fetch(0, '2700'))
puts '#### serial phase'
SegvProbe.new(root, seconds: total / 3, arms: arms, workers: 1).call
puts "#### parallel phase, #{Etc.nprocessors} workers"
SegvProbe.new(root, seconds: total * 2 / 3, arms: arms, workers: Etc.nprocessors).call
