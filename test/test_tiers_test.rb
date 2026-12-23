# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/test_tiers'
require 'fileutils'
require 'open3'
require 'rbconfig'

class TestTiersTest < Minitest::Test
  FILES = %w[
    test/core_test.rb
    test/evaluation_driver_test.rb
    test/release_preflight_test.rb
    test/private_delivery_test.rb
    test/windows_product_test.rb
    test/install_scenarios_test.rb
  ].freeze

  def setup
    @root = Dir.mktmpdir('test-tiers')
    FILES.each do |path|
      full = File.join(@root, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, '')
    end
  end

  def teardown = FileUtils.remove_entry(@root)

  def test_fast_and_infrequent_partition_the_suite
    absolute = FILES.map { |path| File.join(@root, path) }
    fast = TestTiers.select(absolute, 'fast', root: @root)
    infrequent = TestTiers.select(absolute, 'infrequent', root: @root)

    assert_equal [File.join(@root, 'test/core_test.rb')], fast
    assert_equal absolute - fast, infrequent
    assert_equal absolute, TestTiers.select(absolute, 'all', root: @root)
  end

  def test_named_subsystem_tiers_select_only_their_files
    absolute = FILES.map { |path| File.join(@root, path) }

    assert_equal [File.join(@root, 'test/evaluation_driver_test.rb')],
                 TestTiers.select(absolute, 'eval', root: @root)
    assert_equal [File.join(@root, 'test/release_preflight_test.rb')],
                 TestTiers.select(absolute, 'release', root: @root)
    assert_equal [File.join(@root, 'test/private_delivery_test.rb')],
                 TestTiers.select(absolute, 'private', root: @root)
  end
end

class RunTestsTiersIntegrationTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('run-tests-tiers')
    @scratch = Dir.mktmpdir('tiers-scratch')
    FileUtils.mkdir_p(File.join(@root, 'test'))
    %w[Alpha Beta].each { |name| write_test(name) }
    write_test('ReleaseSmoke', file: 'test/release_smoke_test.rb')
    copy_runner
  end

  def teardown = FileUtils.rm_rf([@root, @scratch])

  def test_list_tiers_and_tier_filters_run_expected_counts
    listed, status = run_tier(%w[--list-tiers])
    assert_predicate status, :success?, listed
    assert_includes listed, 'fast'
    assert_includes listed, 'release'

    fast_out, status = run_tier(%w[--fast])
    assert_predicate status, :success?, fast_out
    assert_includes fast_out, 'Total: 2 runs'

    rel_out, status = run_tier(%w[--tier release])
    assert_predicate status, :success?, rel_out
    assert_includes rel_out, 'Total: 1 runs'
  end

  def test_empty_tier_intersection_and_changed_conflict
    empty_out, status = run_tier(%w[--tier release test/alpha_test.rb])
    assert_predicate status, :success?, empty_out
    assert_includes empty_out, 'Total: 0 runs'

    conflict_out, status = run_tier(%w[--fast --changed main])
    refute_predicate status, :success?, conflict_out
    assert_includes conflict_out, 'Cannot combine --changed with --fast or --tier'

    list_conflict, status = run_tier(%w[--list-tiers --changed main])
    refute_predicate status, :success?, list_conflict
    assert_includes list_conflict, 'Cannot combine --list-tiers'
  end

  def test_fast_tier_excludes_infrequent_classes_loaded_transitively
    File.write(File.join(@root, 'test/alpha_test.rb'),
               "require_relative 'release_smoke_test'\nclass AlphaTest < Minitest::Test\n  " \
               "def test_ok = assert(true)\nend\n")

    fast_out, status = run_tier(%w[--fast])
    assert_predicate status, :success?, fast_out
    assert_includes fast_out, 'Total: 2 runs'

    rel_out, status = run_tier(%w[--tier release])
    assert_predicate status, :success?, rel_out
    assert_includes rel_out, 'Total: 1 runs'
  end

  private

  def write_test(name, file: nil)
    body = "require 'minitest/autorun'\nclass #{name}Test < Minitest::Test\n  def test_ok = assert(true)\nend\n"
    File.write(File.join(@root, file || "test/#{name.downcase}_test.rb"), body)
  end

  def copy_runner
    %w[bin/run-tests test/support/worker_plan.rb test/support/test_tiers.rb].each do |path|
      target = File.join(@root, path)
      FileUtils.mkdir_p(File.dirname(target))
      FileUtils.cp(File.expand_path("../#{path}", __dir__), target)
    end
  end

  def run_tier(args)
    env = { 'SHAKA_TEST_WORKERS' => '1', 'SHAKA_TEST_DURATIONS' => File.join(@scratch, 'durations.json'),
            'BUNDLE_GEMFILE' => File.expand_path('../Gemfile', __dir__) }
    Open3.capture2e(env, 'bundle', 'exec', RbConfig.ruby, File.join(@root, 'bin/run-tests'), *args, chdir: @root)
  end
end
