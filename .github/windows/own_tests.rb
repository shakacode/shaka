# frozen_string_literal: true

# Runs one suite file. Some test files load another test file to reuse its helpers. The suite also runs
# that other file by itself, so this leaves its test classes out instead of running them again.
file = File.expand_path(ARGV.shift)
require file

classes = Minitest::Runnable.runnables
loaded, own = classes.partition do |test_class|
  source, = test_class.name && Object.const_source_location(test_class.name)
  source&.end_with?('_test.rb') && !File.identical?(source, file)
end

# Minitest lists a class's tests only once it has a seed, and listing them reseeds Ruby's random numbers.
Minitest.seed = 0
# No run would include a test this file adds to a class it only loads.
changed = loaded.find do |test_class|
  test_class.runnable_methods.any? { File.identical?(test_class.instance_method(it).source_location.first, file) }
end
abort "#{file} adds tests to #{changed}, which another file defines; give them their own class" if changed
abort "#{file} has no tests of its own" if own.all? { it.runnable_methods.empty? }
srand # Minitest picks this run's seed from here.

classes.replace(own)
