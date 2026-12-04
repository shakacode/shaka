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

    # The tag must name the commit, and remote main must contain that commit. Without `fetch`, a
    # remote main commit this checkout lacks is refused instead of fetched, so the check writes nothing.
    def check(commit, fetch: true)
      tagged = remote_tag(@name)
      refuse "remote candidate tag #{@name} is missing or not annotated" unless tagged
      refuse "candidate tag #{@name} names #{tagged}, not #{commit}" unless tagged == commit
      # Replacement refs could give the local history parents that remote main does not have.
      refuse "candidate #{@name} is not on remote main" unless
        git?('--no-replace-objects', 'merge-base', '--is-ancestor', commit, main_tip(fetch))
    end

    # The commit an annotated tag on the remote names, or nil when there is no such annotated tag.
    def remote_tag(name)
      refs = git('ls-remote', REMOTE, "refs/tags/#{name}", "refs/tags/#{name}^{}").lines.to_h { it.split.reverse }
      refs["refs/tags/#{name}^{}"]
    end

    # The newest annotated release tag vX.Y.Z on the remote that is older than this candidate. Only an
    # annotated tag has a peeled ^{} row.
    def previous_release
      refs = git('ls-remote', '--tags', REMOTE, 'refs/tags/v*').lines.map { it.split.last }
      releases = refs.filter_map { it[%r{\Arefs/tags/(v\d+\.\d+\.\d+)\^\{\}\z}, 1] }
      releases.select { release_version(it) < release_version(@name) }.max_by { release_version(it) }
    end

    private

    def release_version(tag) = Gem::Version.new(tag.delete_prefix('v')[/\A\d+\.\d+\.\d+/])

    # Remote main's commit, read from the row named exactly refs/heads/main so no other ref ending in
    # main stands in for it. A merge that landed after this checkout last fetched is fetched by its
    # commit, without touching the checkout's files, branches, or FETCH_HEAD.
    def main_tip(fetch)
      rows = git('ls-remote', '--exit-code', REMOTE, 'refs/heads/main').lines.map(&:split)
      main = rows.find { it.last == 'refs/heads/main' }&.first || refuse('remote main is missing')
      return main if git?('rev-parse', '--verify', '--quiet', "#{main}^{commit}")

      refuse 'remote main is not in this checkout; fetch main and rerun' unless fetch
      git('fetch', '--quiet', '--no-tags', '--no-write-fetch-head', REMOTE, main)
      main
    end

    def git(*) = run!(@env, 'git', '-C', @root, *)
    def git?(*) = system(@env, 'git', '-C', @root, *, out: File::NULL, err: File::NULL)
  end
end
