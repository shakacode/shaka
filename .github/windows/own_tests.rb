# frozen_string_literal: true

# Runs one suite file. Some test files load another test file to reuse its helpers. The suite also runs
# that other file by itself, so this leaves its test classes out instead of running them again. A test
# added to a class another test file defines is left out too, so only the Linux suite runs it.
file = File.expand_path(ARGV.shift)
require file

classes = Minitest::Runnable.runnables
sources = classes.select(&:name).to_h { [it, Object.const_source_location(it.name)&.first] }
own, others = sources.compact.partition { |_, source| File.identical?(source, file) }
# Without this, a path that stopped matching would leave every test out and still pass.
abort "#{file} defines no test class" if own.empty?

classes.replace(classes - others.filter_map { |test_class, source| test_class if source.end_with?('_test.rb') })
