# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/private_source_fixture'
require 'shaka/seam/private_recovery'

# How often private settings lookups start Git, and what they still notice between lookups.
class PrivateGitPathsTest < Minitest::Test
  include PrivateSourceFixture

  def test_one_command_asks_git_once_where_its_worktree_is
    with_private_repository do |root, ref|
      calls = git_calls do
        2.times { Shaka::Seam::PrivateRecovery.new(root:, assign_identity: false) }
        report(root, ref)
      end

      %w[--show-toplevel --git-common-dir --git-dir].each do |option|
        assert_equal(1, calls.count { it.include?(option) }, option)
      end
    end
  end

  def test_a_head_with_a_commit_is_listed_with_one_git_call
    with_private_repository do |root, _ref|
      paths = nil
      calls = git_calls { paths = committed(root) }

      assert_equal Set['README.md'], paths
      assert_equal 1, calls.size
    end
  end

  def test_a_commit_made_between_two_lookups_is_seen
    with_private_repository do |root, _ref|
      committed(root)
      File.write(File.join(root, 'later.md'), "later\n")
      git(root, 'add', 'later.md')
      git(root, 'commit', '--quiet', '-m', 'later')

      assert_equal Set['README.md', 'later.md'], committed(root)
    end
  end

  # The commit is there but its tree is not, so an empty answer would hide committed private files.
  def test_a_commit_that_cannot_be_listed_is_an_error_instead_of_an_empty_list
    with_private_repository do |root, _ref|
      tree = Open3.capture2(GIT_ENV_CLEARED, 'git', '-C', root, 'rev-parse', 'HEAD^{tree}').first.strip
      FileUtils.rm_f(File.join(root, '.git/objects', tree[0, 2], tree[2..]))

      assert_raises(Shaka::Error) { committed(root) }
    end
  end

  # Git can list a tree directly, so the listing itself has to require a commit.
  def test_a_head_that_names_a_tree_is_an_error
    with_private_repository do |root, ref|
      File.write(File.join(root, '.git/HEAD'), Open3.capture2('git', '-C', root, 'rev-parse', 'HEAD^{tree}').first)

      assert_raises(Shaka::Error) { committed(root) }
      assert_raises(Shaka::Error) { report(root, ref) }
    end
  end

  private

  def committed(root)
    git = lambda do |*arguments|
      output, error, status = Shaka::Configuration::PrivateGitPaths.capture(root, *arguments)
      raise Shaka::Error, error unless status.success?

      output
    end
    Shaka::Configuration::PrivateGitPaths.committed(root:, git:)
  end

  # The arguments of every Git call the block makes through PrivateGitPaths.
  def git_calls
    paths = Shaka::Configuration::PrivateGitPaths
    original = paths.method(:command)
    calls = []
    paths.define_singleton_method(:command) { |*arguments| calls.push(arguments) && original.call(*arguments) }
    yield
    calls
  ensure
    paths.define_singleton_method(:command, original)
  end
end
