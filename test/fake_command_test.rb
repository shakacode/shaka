# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/fake_command'
require 'json'

# A fake found by name on PATH receives its arguments and standard input unchanged and
# returns its own exit status. On Windows that path runs through the compiled launcher.
class FakeCommandTest < Minitest::Test
  ARGUMENTS = ['api', 'repos/o/r/issues/1/comments?per_page=100&page=1', 'two words', 'say "hi"',
               '', 'C:\\dir\\', '*.rb', '%PATH%'].freeze

  # It runs from test/, where *.rb matches files, so Ruby on Windows would expand it on a command line.
  def test_a_fake_on_path_receives_arguments_and_input_and_returns_its_status
    Dir.mktmpdir('shaka-fake-command') do |dir|
      FakeCommand.write(dir, 'echo-fake', "require 'json'\nputs JSON.generate([ARGV, STDIN.read])\nexit 3\n")
      output, error, status = Open3.capture3({ 'PATH' => FakeCommand.path(dir) }, 'echo-fake', *ARGUMENTS,
                                             stdin_data: "line one\nline two\n", chdir: __dir__)

      assert_equal 3, status.exitstatus, error
      assert_equal [ARGUMENTS, "line one\nline two\n"], JSON.parse(output)
    end
  end
end
