# frozen_string_literal: true

require_relative 'test_helper'

class AppleGitPathTest < Minitest::Test
  def test_real_tools_go_directly_before_the_launchers
    assert_equal path('/fakes', '/tools', '/usr/bin', '/bin'), resolve(path('/fakes', '/usr/bin', '/bin'), '/tools')
  end

  def test_a_trailing_slash_still_names_the_launchers
    assert_equal path('/tools', '/usr/bin/', '/bin'), resolve(path('/usr/bin/', '/bin'), '/tools')
  end

  def test_another_git_earlier_on_path_is_kept
    original = path('/opt/homebrew/bin', '/usr/bin')
    assert_equal original, AppleGitPath.resolve(original, git: '/opt/homebrew/bin/git', tools: -> { flunk 'looked up' })
  end

  def test_unusable_tools_change_nothing
    assert_equal path('/usr/bin', '/bin'), resolve(path('/usr/bin', '/bin'), nil)
  end

  def test_tools_are_the_folder_of_the_located_git
    skip 'Windows paths have a drive letter' if WINDOWS

    with_git('tools') { |git| assert_equal File.dirname(git), tools(git) }
  end

  def test_a_missing_or_unsafe_location_is_unusable
    [nil, '', 'git', '/nonexistent/bin/git'].each { |found| assert_nil tools(found) }
    ['Xcode Beta.app', "Xcode#{File::PATH_SEPARATOR}Beta.app"].each do |folder|
      with_git(folder) { |git| assert_nil tools(git) }
    end
  end

  def test_other_platforms_never_look_for_apples_tools
    assert_nil AppleGitPath.tools(platform: 'x86_64-linux', locate: -> { flunk 'looked up' })
  end

  # Otherwise a changed lookup would silently bring the launcher's cost back.
  def test_the_suite_does_not_run_apples_launcher
    skip 'No usable Apple tools here' unless AppleGitPath.tools

    refute_equal '/usr/bin/git', TEST_GIT
  end

  private

  def path(*dirs) = dirs.join(File::PATH_SEPARATOR)

  def resolve(original, found) = AppleGitPath.resolve(original, git: '/usr/bin/git', tools: -> { found })

  def tools(found) = AppleGitPath.tools(platform: 'arm64-darwin25', locate: -> { found })

  def with_git(folder)
    Dir.mktmpdir do |root|
      git = File.join(root, folder, 'git')
      FileUtils.mkdir_p(File.dirname(git))
      File.write(git, '')
      yield git
    end
  end
end
