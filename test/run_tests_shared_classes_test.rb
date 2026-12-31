# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/run_tests_fixture'
require 'fileutils'
require 'json'

# How the workers of one bin/run-tests run divide its test classes.
class RunTestsSharedClassesTest < Minitest::Test
  include RunTestsFixture

  # Its test passes once every test in `others` has run.
  WAITING_FIXTURE = <<~RUBY
    require 'minitest/autorun'
    class AlphaFixtureTest < Minitest::Test
      def test_waits
        limit = Time.now + 20
        sleep 0.01 until (%<others>s - File.open(ENV.fetch('MARKER'), 'a+', &:read).split).empty? || Time.now > limit
        assert_operator Time.now, :<=, limit
      end
    end
  RUBY

  TWINS_FIXTURE = <<~'RUBY'
    require 'minitest/autorun'
    %w[one two].each do |twin|
      Class.new(Minitest::Test) do
        define_singleton_method(:name) { 'TwinFixtureTest' }
        define_method("test_#{twin}") { File.write(ENV.fetch('MARKER'), "0 twin##{twin}\n", mode: 'a') }
      end
    end
  RUBY

  def setup
    @directory = Dir.mktmpdir('run-tests-shared').tap { FileUtils.mkdir_p(File.join(it, 'test')) }
    @marker = File.join(@directory, 'ran.txt')
    @durations = File.join(@directory, 'durations.json')
  end

  def teardown = FileUtils.remove_entry(@directory)

  # Break caught: with a fixed share for each worker, a class slower than its record held back the classes
  # behind it while the other workers had nothing left to do. SEED makes the old shares run it first.
  def test_a_free_worker_takes_the_classes_a_busy_worker_has_not_started
    files = [waiting_fixture(%w[beta#one delta#one gamma#one]), *%w[beta delta gamma].map { fixture(it, %w[one]) }]
    record('Alpha' => 3.0, 'Beta' => 2.0, 'Delta' => 2.0, 'Gamma' => 2.0)

    run_passing(files, workers: 2, env: { 'SEED' => '3' })

    assert_equal %w[beta#one delta#one gamma#one], tests_ran
  end

  def test_the_slowest_recorded_classes_start_first
    record('Alpha' => 1.0, 'Beta' => 9.0, 'Gamma' => 8.0)
    run_passing(%w[alpha beta gamma].map { fixture(it, %w[one]) }, workers: 1)

    assert_equal(%w[beta#one gamma#one alpha#one], File.readlines(@marker).map { it.split.last })
  end

  def test_shards_with_different_worker_counts_run_each_class_once
    names = %w[a b c d e f g]
    names.each { fixture(it, %w[one]) }
    run_passing(['--shard', '1/2'], workers: 2)
    run_passing(['--shard', '2/2'], workers: 3)

    assert_equal names.map { "#{it}#one" }, tests_ran
  end

  # Break caught: a name listed twice was taken twice, and each time both classes ran.
  def test_two_classes_with_one_name_each_run_once
    path = File.join(@directory, 'test', 'twins_test.rb')
    File.write(path, TWINS_FIXTURE)
    run_passing([path], workers: 2)

    assert_equal %w[twin#one twin#two], tests_ran
  end

  # Break caught: passed on unchanged, 65536 was not the seed 1 that Minitest makes of it, and this fixture's
  # test, which exists only under seed 1, did not run.
  def test_seed_means_what_it_means_to_minitest
    output, status = run_tests([custom_runnable_fixture(failing: true)], workers: 2, env: { 'SEED' => '65536' })

    refute_predicate status, :success?, output
    assert_equal %w[custom#check], tests_ran
  end

  # Break caught: the workers rely on Minitest calling the class that hands out the others. An upgrade that
  # stopped calling it would run no tests and pass.
  def test_a_run_fails_when_minitest_never_asks_for_a_class
    path = File.join(@directory, 'test', 'ignored_test.rb')
    File.write(path, "require 'minitest/autorun'\ndef Minitest.run_all_suites(*) = nil\n")
    output, status = run_tests([path, fixture('alpha', %w[one])], workers: 2)

    refute_predicate status, :success?, output
    assert_includes output, 'A worker finished without asking for a test class'
  end

  private

  def record(times) = File.write(@durations, JSON.generate(times.transform_keys { "#{it}FixtureTest" }))

  def run_passing(files, **)
    output, status = run_tests(files, **)

    assert_predicate status, :success?, output
  end

  def waiting_fixture(others)
    File.join(@directory, 'test', 'alpha_test.rb').tap do |path|
      File.write(path, format(WAITING_FIXTURE, others: others.inspect))
    end
  end
end
