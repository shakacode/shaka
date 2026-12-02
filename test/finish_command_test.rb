# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'fileutils'
require 'stringio'
require 'tmpdir'
require 'shaka/finish/command'
require_relative 'finish_test'

# The finish command reads the live PR through gh and prints the plan.
class FinishCommandTest < Minitest::Test
  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL

  def test_a_gh_inside_the_checkout_never_runs
    Dir.mktmpdir do |directory|
      checkout, path = two_gh_commands(directory)

      output, status = with_path(path) { capture { Shaka::Finish::Command.run(['acme/app', '7', '--root', checkout]) } }

      assert_equal [0, FinishTest::HEAD], [status, JSON.parse(output).fetch('head')]
      refute_path_exists File.join(directory, 'candidate-ran')
    end
  end

  def test_the_command_reads_the_pr_named_by_url_and_prints_the_plan
    calls = []
    runner = lambda do |*argv|
      calls << argv
      [JSON.generate(PULL), '', STATUS.new(0)]
    end

    output, status = capture { Shaka::Finish::Command.run(['https://github.com/acme/app/pull/7', '--review'], runner:) }

    assert_equal 0, status
    assert_equal %w[gh pr view 7 --repo acme/app --json], calls.first.first(7)
    assert_includes JSON.parse(output).fetch('steps'), 'review'
  end

  def test_the_command_refuses_a_missing_pr_number
    _output, status = capture { Shaka::Finish::Command.run(['acme/app'], runner: ->(*) { flunk 'read GitHub' }) }

    assert_equal 1, status
  end

  private

  # A checkout whose bin/gh comes first on PATH and would leave a sentinel, then a trusted gh that prints the PR.
  def two_gh_commands(directory)
    checkout = File.join(directory, 'checkout')
    trusted = File.join(directory, 'trusted')
    FileUtils.mkdir_p([File.join(checkout, 'bin'), trusted])
    system('git', 'init', '-q', checkout, exception: true)
    script(File.join(checkout, 'bin', 'gh'), "touch #{File.join(directory, 'candidate-ran')}\nexit 1")
    script(File.join(trusted, 'gh'), "cat <<'JSON'\n#{JSON.generate(PULL)}\nJSON")
    [checkout, [File.join(checkout, 'bin'), trusted, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)]
  end

  def script(file, body)
    File.write(file, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, file)
  end

  def with_path(path)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = original
  end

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
