# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Test files and a launcher for RunTestsTest, which starts bin/run-tests in a temporary directory.
module RunTestsFixture
  RUNNER = File.expand_path('../../bin/run-tests', __dir__)
  NESTED_FIXTURE = <<~RUBY
    require 'minitest/autorun'
    require 'open3'
    class NestedCallerTest < Minitest::Test
      def test_nested
        out, status = Open3.capture2e(*%<cmd>s)
        assert status.success? && out.include?('Total: 2 runs'), out
      end
    end
  RUBY
  CUSTOM_RUNNABLE_FIXTURE = <<~RUBY
    require 'minitest/autorun'
    class CustomRunnableFixtureTest < Minitest::Test
      def self.runnable_methods = Minitest.seed == 1 ? ['custom_check'] : []
      def custom_check
        File.write(ENV.fetch('MARKER'), "\#{Process.pid} custom#check\\n", mode: 'a')
        flunk 'custom check failed' if %<failing>s
      end
    end
  RUBY

  private

  def latin1_fixture
    File.join(@directory, 'latin1_test.rb').tap do |path|
      File.write(path, <<~'RUBY')
        require 'minitest/autorun'

        class Latin1FixtureTest < Minitest::Test
          def test_latin1
            $stdout.binmode.write("caf\xE9\n".b)
            assert true
          end
        end
      RUBY
    end
  end

  def locale_fixture
    File.join(@directory, 'locale_test.rb').tap do |path|
      File.write(path, <<~RUBY)
        require 'minitest/autorun'

        class LocaleFixtureTest < Minitest::Test
          def test_utf8
            puts 'café'
            assert_equal Encoding::UTF_8, Encoding.default_external
          end
        end
      RUBY
    end
  end

  # Each test appends "PID class#test" to the marker file, so a test can see which worker ran it.
  def fixture(name, tests, failing: false)
    File.join(@directory, 'test', "#{name}_test.rb").tap do |path|
      File.write(path, "require 'minitest/autorun'\n\nclass #{name.capitalize}FixtureTest < Minitest::Test\n" \
                       "#{tests.map { |test| fixture_method(name, test, failing) }.join}end\n")
    end
  end

  def anonymous_fixture(label = 'anon')
    File.join(@directory, 'test', "#{label}_test.rb").tap do |path|
      File.write(path, <<~RUBY)
        require 'minitest/autorun'

        Class.new(Minitest::Test) do
          def test_anonymous
            File.write(ENV.fetch('MARKER'), "\#{Process.pid} #{label}#anonymous\\n", mode: 'a')
            assert true
          end
        end
      RUBY
    end
  end

  def nested_runner_fixture(inner_files)
    cmd = ['bundle', 'exec', RbConfig.ruby, RUNNER, *inner_files].inspect
    File.join(@directory, 'nested_caller_test.rb').tap { |path| File.write(path, format(NESTED_FIXTURE, cmd:)) }
  end

  def custom_runnable_fixture(failing: false)
    File.join(@directory, 'test', 'custom_runnable_test.rb').tap do |path|
      File.write(path, format(CUSTOM_RUNNABLE_FIXTURE, failing:))
    end
  end

  def fixture_method(name, test, failing)
    <<~RUBY
      def test_#{test}
        File.write(ENV.fetch('MARKER'), "\#{Process.pid} #{name}##{test}\\n", mode: 'a')
        flunk '#{name} #{test} failed' if #{failing}
      end
    RUBY
  end

  # bin/validate starts the runner under bundle exec, so its workers load the bundle's Minitest.
  # With no files, the runner takes the whole suite: every fixture under the temporary test directory.
  def run_tests(files, workers:, env: {})
    env = { 'MARKER' => @marker, 'SHAKA_TEST_WORKERS' => workers.to_s, 'SHAKA_TEST_DURATIONS' => @durations,
            'BUNDLE_GEMFILE' => File.expand_path('../../Gemfile', __dir__) }.merge(env)
    Open3.capture2e(env, 'bundle', 'exec', RbConfig.ruby, RUNNER, *files, chdir: @directory)
  end

  # Every fixture test that ran, as "class#test", sorted; a test that ran twice appears twice.
  def tests_ran = File.readlines(@marker).map { it.split.last }.sort

  # The fixture names each worker ran, one sorted list per worker process.
  def workers_ran
    runs = File.readlines(@marker, chomp: true).map(&:split)
    runs.group_by(&:first).values.map { |rows| rows.map { it.last[/\w+/] }.uniq.sort }.sort
  end
end
