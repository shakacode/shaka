# frozen_string_literal: true

# Issue 799: the Shaka-free arms only, for the Ruby that runs this script.
require 'etc'
require_relative 'probe'

puts RUBY_DESCRIPTION
SegvProbe.new(File.expand_path('../../..', __dir__), seconds: Integer(ARGV.fetch(0, '2700')),
              arms: [['raw', 8], ['replay', 8]], workers: Etc.nprocessors).call
