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

# No run would include a test this file adds to a class it only loads.
loaded.each do |test_class|
  added = test_class.public_instance_methods(false).grep(/\Atest_/).any? do |name|
    File.identical?(test_class.instance_method(name).source_location.first, file)
  end
  abort "#{file} adds tests to #{test_class}, which another file defines; give them their own class" if added
end
abort "#{file} has no tests of its own" if own.all? { it.public_instance_methods.grep(/\Atest_/).empty? }

classes.replace(own)
