# frozen_string_literal: true

require_relative '../../skills/shaka/lib/shaka/workflow_version'
require_relative 'shell'

module ShakaRelease
  # A tested release candidate: an annotated vVERSION.rc.N tag on a commit that remote main contains.
  # Releasing it publishes the tested commit, so main can keep taking merges while it is tested.
  class Candidate
    include Shell

    NAME = /\Av(?<version>\d+\.\d+\.\d+)\.rc\.[1-9]\d*\z/
    REMOTE = 'https://github.com/shakacode/shaka.git'

    attr_reader :name

    def initialize(root:, name:, env: {})
      refuse "candidate #{name.inspect} must be named vX.Y.Z.rc.N" unless name.is_a?(String) && name.match?(NAME)
      @root = root
      @name = name
      # Clears inherited repository overrides, as preflight does, so Git reads only this checkout.
      @env = env.merge(Shaka::WorkflowVersion::GIT_ENVIRONMENT)
    end

    def version = @name[NAME, :version]

    def check_version(version)
      refuse "candidate #{@name} does not match version #{version}" unless self.version == version
    end

    # The tag must name the commit, and remote main must contain that commit.
    def check(commit)
      tagged = remote_tag(@name)
      refuse "remote candidate tag #{@name} is missing or not annotated" unless tagged
      refuse "candidate tag #{@name} names #{tagged}, not #{commit}" unless tagged == commit
      refuse "candidate #{@name} is not on remote main" unless git?('merge-base', '--is-ancestor', commit, main_tip)
    end

    # The commit an annotated tag on the remote names, or nil when there is no such annotated tag.
    def remote_tag(name)
      refs = git('ls-remote', REMOTE, "refs/tags/#{name}", "refs/tags/#{name}^{}").lines.to_h { it.split.reverse }
      refs["refs/tags/#{name}^{}"]
    end

    private

    # Fetches remote main by its full name, so no other ref ending in main stands in for it and merges
    # that land while prepare runs are present. The checkout's files and branches stay unchanged.
    def main_tip
      git('fetch', '--quiet', '--no-tags', REMOTE, 'refs/heads/main')
      git('rev-parse', '--verify', 'FETCH_HEAD^{commit}').strip
    end

    def git(*) = run!(@env, 'git', '-C', @root, *)
    def git?(*) = system(@env, 'git', '-C', @root, *, out: File::NULL, err: File::NULL)
  end
end
