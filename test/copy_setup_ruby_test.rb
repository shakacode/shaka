# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'rbconfig'
require 'tmpdir'
require 'shaka/copy_setup'

# Every later project runs the copy and the Ruby that setup records, so setup refuses either one
# when it belongs to the project being worked in, and says how to finish when it cannot write.
class CopySetupRubyTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir('shaka-copy-ruby'))
    @skill = File.join(@root, 'home', '.agents', 'skills', 'shaka')
    @project = File.join(@root, 'project')
    FileUtils.mkdir_p([@skill, File.join(@project, '.git'), File.join(@project, 'bin')])
  end

  def teardown = FileUtils.remove_entry(@root)

  # A link inside the project could later point somewhere else, so setup records its target.
  def test_setup_records_the_target_of_a_ruby_link_inside_the_checkout
    link = File.join(@project, 'bin', 'ruby')
    File.symlink(RbConfig.ruby, link)
    capture_io { assert_equal 0, Shaka::CopySetup.run([], skill: @skill, ruby: link, directory: @project) }
    assert_equal "#{File.realpath(RbConfig.ruby)}\n", File.read(File.join(@skill, '.shaka-ruby'))
  end

  def test_setup_refuses_a_ruby_inside_the_checkout_being_worked_in
    ruby = File.join(@project, 'bin', 'ruby')
    File.write(ruby, '')
    status = nil
    _, error = capture_io { status = Shaka::CopySetup.run([], skill: @skill, ruby:, directory: @project) }
    assert_equal 1, status
    assert_includes error, "The Ruby running setup, #{ruby}, is inside #{@project}"
    refute_path_exists File.join(@skill, '.shaka-ruby')
  end

  def test_setup_refuses_a_copy_that_is_the_checkout_root
    FileUtils.mkdir_p(File.join(@skill, '.git'))
    status, error = run_setup(directory: @skill)
    assert_equal 1, status
    assert_includes error, "This Shaka copy is inside #{@skill}"
  end

  def test_a_protected_skill_folder_names_the_terminal_command
    skip('root and Windows ACLs ignore the folder mode') if Process.uid.zero? || Gem.win_platform?
    File.chmod(0o555, @skill)
    status, error = run_setup(directory: @root)
    File.chmod(0o755, @skill)
    assert_equal 1, status
    assert_includes error, "Run `#{@skill}/scripts/shaka setup` in your own terminal"
  end

  private

  def run_setup(directory:)
    status = nil
    _, error = capture_io { status = Shaka::CopySetup.run([], skill: @skill, ruby: RbConfig.ruby, directory:) }
    [status, error]
  end
end
