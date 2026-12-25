# frozen_string_literal: true

require 'open3'
require_relative 'git_memo'
require_relative 'paths'
require_relative '../error'

module Shaka
  module Configuration
    # Keep invalid Git path bytes intact while matching valid paths to filesystem strings.
    module PrivateGitPaths
      module_function

      # Git's repository-local variables override -C, including its index and object store.
      GIT_ENVIRONMENT = %w[GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
                           GIT_OBJECT_DIRECTORY GIT_DIR GIT_WORK_TREE GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE
                           GIT_INDEX_FILE GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE GIT_PREFIX
                           GIT_SHALLOW_FILE GIT_COMMON_DIR GIT_CEILING_DIRECTORIES]
                        .to_h { |name| [name, nil] }.freeze

      def command(*) = Open3.capture3(GIT_ENVIRONMENT, 'git', *)
      def capture(root, *) = command('-C', root, *)

      def parse(output)
        output.b.split("\0".b).map do |path|
          native = path.dup.force_encoding(Encoding::UTF_8)
          native.valid_encoding? ? native : path
        end
      end

      # The worktree root and the directory its worktrees share stay the same while one command runs.
      def toplevel(root:, git:)
        GitMemo.fetch([:private_toplevel, root]) { File.realpath(git.call('rev-parse', '--show-toplevel').strip) }
      end

      def common_git_dir(root:, git:)
        GitMemo.fetch([:private_common_git_dir, root]) do
          File.realpath(File.expand_path(git.call('rev-parse', '--git-common-dir').strip, root))
        end
      end

      # HEAD nearly always has a commit, so only a failed listing asks Git why.
      def committed(root:, git:)
        listed, _, status = capture(root, 'ls-tree', '-r', '-z', '--name-only', 'HEAD^{commit}')
        status.success? ? parse(listed).to_set : committed_without_listing(root:, git:)
      end

      # An unborn branch has no committed paths; anything else that cannot be listed is an error.
      def committed_without_listing(root:, git:)
        _, _, status = capture(root, 'rev-parse', '--verify', '--quiet', 'HEAD^{commit}')
        return parse(git.call('ls-tree', '-r', '-z', '--name-only', 'HEAD')).to_set if status.success?

        branch, _, symbolic = capture(root, 'symbolic-ref', '--quiet', 'HEAD')
        raise Error, 'Cannot inspect candidate HEAD' unless symbolic.success?

        _, _, existing = capture(root, 'show-ref', '--verify', '--quiet', branch.strip)
        raise Error, 'Cannot inspect candidate HEAD' unless existing.exitstatus == 1

        Set.new
      end

      def verify_trusted_tree!(root:, sha:, git:)
        GitMemo.fetch([:private_trusted_tree, root, sha]) do
          paths = parse(git.call('ls-tree', '-r', '-z', '--name-only', sha, Paths::DIRECTORY))
          git.call('cat-file', '-e', "#{sha}:#{Paths::CONTRACT}") if paths.include?(Paths::CONTRACT)
        end
      end
    end
  end
end
