# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'tmpdir'
require 'shaka/copy_setup'

# Every later project runs the Ruby that setup records, so setup refuses one from this project.
class CopySetupRubyTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir('shaka-copy-ruby'))
    @skill = File.join(@root, 'home', '.agents', 'skills', 'shaka')
    @project = File.join(@root, 'project')
    FileUtils.mkdir_p([@skill, File.join(@project, '.git'), File.join(@project, 'bin')])
  end

  def teardown = FileUtils.remove_entry(@root)

  def test_setup_refuses_a_ruby_inside_the_checkout_being_worked_in
    ruby = File.join(@project, 'bin', 'ruby')
    File.write(ruby, '')
    status = nil
    _, error = capture_io { status = Shaka::CopySetup.run([], skill: @skill, ruby:, directory: @project) }
    assert_equal 1, status
    assert_includes error, "The Ruby running setup, #{ruby}, is inside #{@project}"
    refute_path_exists File.join(@skill, '.shaka-ruby')
  end
end
