# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'rbconfig'
require 'shaka/update_check'

# Which PATH entries the update check searches. The Windows check on pull requests runs this file too.
class UpdateCheckPathTest < Minitest::Test
  LAUNCH = Shaka::UpdateCheck::Launch
  RUBY = File.basename(RbConfig.ruby)

  def test_windows_keeps_folders_named_from_a_drive_or_a_server
    ['C:\\Program Files\\Git\\cmd', 'd:/tools', '\\\\server\\share\\bin', '//server/share/bin'].each do |entry|
      assert LAUNCH.absolute?(entry, windows: true), entry
    end
  end

  # Each names a folder under wherever the check started, or on whichever drive that was.
  def test_windows_drops_entries_that_depend_on_the_starting_folder
    ['', '.', 'bin', '..\\bin', 'C:', 'C:bin', '\\bin', '/bin'].each do |entry|
      refute LAUNCH.absolute?(entry, windows: true), entry.inspect
    end
  end

  def test_other_systems_keep_only_entries_from_the_root
    assert LAUNCH.absolute?('/usr/bin', windows: false)
    ['', '.', 'bin', 'C:/tools', '\\bin'].each { |entry| refute LAUNCH.absolute?(entry, windows: false), entry.inspect }
  end

  def test_a_command_is_found_in_an_absolute_folder_and_never_in_a_relative_one
    Dir.mktmpdir('shaka-update-path') do |directory|
      planted = File.join(directory, 'bin', RUBY)
      FileUtils.mkdir_p(File.dirname(planted))
      File.write(planted, 'planted')
      File.chmod(0o755, planted)
      path = ['bin', '', File.dirname(RbConfig.ruby)].join(File::PATH_SEPARATOR)

      assert_equal 'ran', Dir.chdir(directory) { capture(path, RUBY, '--disable-gems', '-e', 'print "ran"') }
    end
  end

  def test_the_installed_git_is_found
    assert_includes capture(folder_holding('git'), 'git', '--version'), 'git version'
  end

  def test_the_installed_gh_is_found
    skip 'gh is not installed' unless (folder = folder_holding('gh'))

    assert_includes capture(folder, 'gh', '--version'), 'gh version'
  end

  private

  # PATH holds only what a test needs: listing every folder of a Windows runner's PATH can crash Ruby 3.4.6
  # (see test/windows_local_review_test.rb).
  def capture(path, *command)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    output, error, success = LAUNCH.capture(command, Dir.tmpdir)
    assert success, error
    output
  ensure
    ENV['PATH'] = original
  end

  def folder_holding(name)
    file = Gem.win_platform? ? "#{name}.exe" : name
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).find { |folder| File.file?(File.join(folder, file)) }
  end
end
