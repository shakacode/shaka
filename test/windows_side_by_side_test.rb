# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../.github/windows/product_tests'
require_relative '../.github/windows/side_by_side'

# Sections named together on bin/windows-exercise each run in their own process.
class WindowsSideBySideTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  # Each section waits for the other's file, so running them in turn would fail the first one.
  WAIT_FOR_THE_OTHER = <<~RUBY
    File.write(File.join(__dir__, ARGV.first), '')
    other = File.join(__dir__, (%w[one two] - ARGV).first)
    1000.times { File.exist?(other) ? exit : sleep(0.02) }
    exit 1
  RUBY

  def test_runs_every_section_and_reports_the_one_that_failed
    output, passed = run_sections('puts "ran " + ARGV.first; exit(ARGV.first != "bad")', %w[good bad last])

    refute passed
    assert_includes output, "::group::good\nran good\n::endgroup::\nPASS section good\n"
    assert_includes output, "::group::bad\nran bad\n::endgroup::\nFAIL section bad\n"
    assert_includes output, "ran last\n::endgroup::\nPASS section last\n"
  end

  def test_passes_when_every_section_passes
    assert run_sections('puts ARGV.first', %w[one two]).last
  end

  def test_sections_overlap
    output, passed = run_sections(WAIT_FOR_THE_OTHER, %w[one two])

    assert passed, output
  end

  def test_a_section_killed_by_a_crash_fails
    skip 'Signals need a POSIX system' if Gem.win_platform?

    refute run_sections('Process.kill(:KILL, Process.pid); sleep 5', %w[crash other]).last
  end

  def test_every_product_test_file_exists_in_exactly_one_group
    files = WindowsProductTests::GROUPS.values.flatten

    assert_equal files.uniq, files
    assert_empty(files.reject { |file| File.file?(File.join(ROOT, file)) })
  end

  private

  def run_sections(script, sections)
    Dir.mktmpdir('windows-side-by-side') do |directory|
      command = File.join(directory, 'exercise.rb').tap { File.write(it, script) }
      passed = nil
      output, = capture_io { passed = WindowsSideBySide.new(command, sections).call }
      # On Windows a section writes CRLF to its log.
      [output.delete("\r"), passed]
    end
  end
end
