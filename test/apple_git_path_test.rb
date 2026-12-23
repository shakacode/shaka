# frozen_string_literal: true

require_relative 'test_helper'

class AppleGitPathTest < Minitest::Test
  def test_real_tools_go_directly_before_the_launchers
    with_tools do |tools, git|
      assert_equal "/fakes:#{tools}:/usr/bin:/bin", resolve('/fakes:/usr/bin:/bin', locate: -> { git })
    end
  end

  def test_another_git_earlier_on_path_is_kept
    path = '/opt/homebrew/bin:/usr/bin'
    assert_equal path, AppleGitPath.resolve(path, git: '/opt/homebrew/bin/git', locate: -> { flunk 'looked up' })
  end

  def test_an_unknown_or_missing_location_changes_nothing
    [nil, '', 'git', '/nonexistent/bin/git'].each do |found|
      assert_equal '/usr/bin:/bin', resolve('/usr/bin:/bin', locate: -> { found })
    end
  end

  # Otherwise a changed lookup would silently bring the launcher's cost back.
  def test_the_suite_does_not_run_apples_launcher
    skip 'Only macOS has the launcher' unless RUBY_PLATFORM.include?('darwin')

    refute_equal '/usr/bin/git', TEST_GIT
  end

  private

  def resolve(path, locate:) = AppleGitPath.resolve(path, git: '/usr/bin/git', locate:)

  def with_tools
    Dir.mktmpdir do |tools|
      git = File.join(tools, 'git')
      File.write(git, '')
      File.chmod(0o755, git)
      yield tools, git
    end
  end
end
