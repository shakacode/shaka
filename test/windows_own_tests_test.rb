# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../.github/windows/suite'

# The Windows suite runs each file alone, so a file loaded only for its helpers must not run its tests again.
class WindowsOwnTestsTest < Minitest::Test
  include WithRubyGems

  LOADED = <<~RUBY
    require 'minitest/autorun'
    module Steps; def step = :shared; end
    class LoadedTest < Minitest::Test
      def test_loaded = puts('ran loaded')
    end
  RUBY

  def test_leaves_out_the_tests_of_a_loaded_test_file_and_keeps_its_helpers
    output, status = run_file(<<~RUBY)
      class OwnTest < Minitest::Test
        include Steps
        def test_own = puts("ran own \#{step}")
      end
    RUBY

    assert_predicate status, :success?, output
    assert_includes output, 'ran own shared'
    refute_includes output, 'ran loaded'
  end

  def test_keeps_inherited_tests
    output, status = run_file("class OwnTest < LoadedTest; end\n")

    assert_predicate status, :success?, output
    assert_equal 1, output.scan('ran loaded').size
  end

  def test_refuses_tests_added_to_a_class_another_file_defines
    own = "class OwnTest < Minitest::Test\n  def test_own = puts('ran own')\nend\n"
    ["class LoadedTest\n  def test_added = puts('ran added')\nend\n",
     "module Added\n  def test_added = puts('ran added')\nend\nLoadedTest.include(Added)\n"].each do |added|
      output, status = run_file(own + added)

      refute_predicate status, :success?
      assert_includes output, 'own_test.rb adds tests to LoadedTest'
      refute_includes output, 'ran '
    end
  end

  def test_runs_the_tests_a_class_selects_itself
    output, status = run_file(<<~RUBY)
      class OwnTest < Minitest::Test
        def self.runnable_methods = ['custom_check']
        def custom_check = puts('ran custom')
      end
    RUBY

    assert_predicate status, :success?, output
    assert_equal 1, output.scan('ran custom').size
  end

  def test_reports_a_failing_test
    output, status = run_file("class OwnTest < Minitest::Test\n  def test_own = flunk('broken')\nend\n")

    refute_predicate status, :success?
    assert_includes output, 'broken'
  end

  def test_fails_when_no_test_would_run
    ['', "class OwnTest < Minitest::Test; end\n"].each do |body|
      output, status = run_file(body)

      refute_predicate status, :success?
      assert_includes output, 'own_test.rb has no tests of its own'
    end
  end

  def test_fails_when_a_file_that_loads_no_other_test_is_empty
    output, status = run_file("class OwnTest < Minitest::Test; end\n", loads: 'minitest/autorun')

    refute_predicate status, :success?
    assert_includes output, 'own_test.rb has no tests of its own'
  end

  def test_the_suite_runs_files_this_way
    command = WindowsSuite.new(File.expand_path('..', __dir__)).suite_file_command('test/a_test.rb')

    assert_equal ['.github/windows/own_tests.rb', 'test/a_test.rb'], command.last(2)
  end

  private

  def run_file(body, loads: './loaded_test')
    Dir.mktmpdir do |root|
      File.write(File.join(root, 'loaded_test.rb'), LOADED)
      File.write(File.join(root, 'own_test.rb'), "require '#{loads}'\n#{body}")
      script = File.expand_path('../.github/windows/own_tests.rb', __dir__)
      return Open3.capture2e(RbConfig.ruby, script, 'own_test.rb', chdir: root)
    end
  end
end
