# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/fake_command'
require 'json'

# A fake found by name on PATH receives its arguments and standard input unchanged and
# returns its own exit status. On Windows that path runs through the compiled launcher.
class FakeCommandTest < Minitest::Test
  ARGUMENTS = ['api', 'repos/o/r/issues/1/comments?per_page=100&page=1', 'two words', 'say "hi"',
               '', 'C:\\dir\\', '*.rb', '%PATH%'].freeze

  def test_a_fake_on_path_receives_arguments_and_input_and_returns_its_status
    Dir.mktmpdir('shaka-fake-command') do |dir|
      FakeCommand.write(dir, 'echo-fake', "require 'json'\nputs JSON.generate([ARGV, STDIN.read])\nexit 3\n")
      output, error, status = Open3.capture3({ 'PATH' => FakeCommand.path(dir) }, 'echo-fake', *ARGUMENTS,
                                             stdin_data: "line one\nline two\n")

      assert_equal 3, status.exitstatus, error
      assert_equal [ARGUMENTS, "line one\nline two\n"], JSON.parse(output)
    end
  end

  # A fixture that rewrites its fake to a bare or drive-relative interpreter must not start it. Run from
  # Ruby's own directory, both names reach a real ruby.exe, so only the launcher's check refuses them.
  def test_the_windows_launcher_refuses_an_interpreter_without_a_full_path
    skip 'The launcher exists only on Windows' unless FakeCommand.windows?

    ['ruby', "#{RbConfig.ruby[0, 2]}#{File.basename(RbConfig.ruby)}"].each do |interpreter|
      error, status = run_with_interpreter(interpreter)

      assert_equal 127, status.exitstatus, interpreter
      assert_includes error, 'does not name an interpreter by full path'
    end
  end

  private

  def run_with_interpreter(interpreter)
    Dir.mktmpdir('shaka-fake-command') do |dir|
      path = FakeCommand.write(dir, 'bare-fake', "exit 0\n")
      File.binwrite(path, "#!#{interpreter}\nexit 0\n")
      _output, error, status = Open3.capture3({ 'PATH' => FakeCommand.path(dir) }, 'bare-fake',
                                              chdir: File.dirname(RbConfig.ruby))
      [error, status]
    end
  end
end
