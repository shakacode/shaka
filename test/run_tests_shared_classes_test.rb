# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/run_tests_fixture'
require 'fileutils'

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

  def setup
    @directory = Dir.mktmpdir('run-tests-shared').tap { FileUtils.mkdir_p(File.join(it, 'test')) }
    @marker = File.join(@directory, 'ran.txt')
    @durations = File.join(@directory, 'durations.json')
  end

  def teardown = FileUtils.remove_entry(@directory)

  # Break caught: with a fixed share for each worker, a class slower than its record held back the classes
  # behind it while the other workers had nothing left to do.
  # With this seed, the old fixed shares ran the waiting class before the one it waits for.
  def test_a_free_worker_takes_the_classes_a_busy_worker_has_not_started
    files = [waiting_fixture(%w[beta#one gamma#one]), *%w[beta gamma].map { fixture(it, %w[one]) }]
    File.write(@durations, '{"AlphaFixtureTest":1.0,"BetaFixtureTest":1.0,"GammaFixtureTest":1.0}')
    output, status = run_tests(files, workers: 2, env: { 'SEED' => '3' })

    assert_predicate status, :success?, output
    assert_equal %w[beta#one gamma#one], tests_ran
  end

  def test_the_longest_recorded_classes_start_first
    files = %w[alpha beta gamma].map { fixture(it, %w[one]) }
    File.write(@durations, '{"AlphaFixtureTest":1.0,"BetaFixtureTest":3.0,"GammaFixtureTest":2.0}')
    output, status = run_tests(files, workers: 1)

    assert_predicate status, :success?, output
    assert_equal(%w[beta#one gamma#one alpha#one], File.readlines(@marker).map { it.split.last })
  end

  private

  def waiting_fixture(others)
    File.join(@directory, 'test', 'alpha_test.rb').tap do |path|
      File.write(path, format(WAITING_FIXTURE, others: others.inspect))
    end
  end
end
