# frozen_string_literal: true

# Runs one suite file. Some test files load another test file to reuse its helpers. The suite also runs
# that other file by itself, so this leaves its tests out instead of running them again.
file = File.expand_path(ARGV.shift)
require file

# A loaded class stays when this file adds a test to it, because no other run has that test.
loaded_only = lambda do |test_class|
  source, = test_class.name && Object.const_source_location(test_class.name)
  next false if source.nil? || !source.end_with?('_test.rb') || File.identical?(source, file)

  test_class.public_instance_methods(false).grep(/\Atest_/).none? do |name|
    File.identical?(test_class.instance_method(name).source_location.first, file)
  end
end

classes = Minitest::Runnable.runnables
loaded = classes.select(&loaded_only)
own = classes - loaded
tests = own.sum { |test_class| test_class.public_instance_methods.grep(/\Atest_/).size }
abort "#{file} has no tests of its own" if loaded.any? && tests.zero?

classes.replace(own)
