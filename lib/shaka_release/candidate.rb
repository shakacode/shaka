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
      refs = git('ls-remote', REMOTE, "refs/tags/#{@name}", "refs/tags/#{@name}^{}").lines.to_h { it.split.reverse }
      tagged = refs["refs/tags/#{@name}^{}"]
      refuse "remote candidate tag #{@name} is missing or not annotated" unless tagged
      refuse "candidate tag #{@name} names #{tagged}, not #{commit}" unless tagged == commit
      main = git('ls-remote', '--exit-code', REMOTE, 'refs/heads/main').split.first
      refuse 'remote main is not in this checkout; fetch main and rerun' unless git?('rev-parse', '--verify',
                                                                                     '--quiet', "#{main}^{commit}")
      refuse "candidate #{@name} is not on remote main" unless git?('merge-base', '--is-ancestor', commit, main)
    end

    private

    def git(*) = run!(@env, 'git', '-C', @root, *)
    def git?(*) = system(@env, 'git', '-C', @root, *, out: File::NULL, err: File::NULL)
  end
end
