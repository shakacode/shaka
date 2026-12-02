# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'stringio'
require 'shaka/finish'
require_relative 'finish_test'

# The finish command reads the live PR through gh and prints the plan.
class FinishCommandTest < Minitest::Test
  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL

  def test_the_command_reads_the_pr_named_by_url_and_prints_the_plan
    calls = []
    runner = lambda do |*argv|
      calls << argv
      [JSON.generate(PULL), '', STATUS.new(0)]
    end

    output, status = capture { Shaka::Finish.run(['https://github.com/acme/app/pull/7', '--review'], runner:) }

    assert_equal 0, status
    assert_equal %w[gh pr view 7 --repo acme/app --json], calls.first.first(7)
    assert_includes JSON.parse(output).fetch('steps'), 'review'
  end

  def test_the_command_refuses_a_missing_pr_number
    _output, status = capture { Shaka::Finish.run(['acme/app'], runner: ->(*) { flunk 'read GitHub' }) }

    assert_equal 1, status
  end

  private

  def capture
    stdout = StringIO.new
    original = $stdout
    $stdout = stdout
    stderr = $stderr
    $stderr = StringIO.new
    status = yield
    [stdout.string, status]
  ensure
    $stdout = original
    $stderr = stderr
  end
end
