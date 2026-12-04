# frozen_string_literal: true

require_relative '../../skills/shaka/lib/shaka/install/version'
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
      # Local history checks ignore grafts and replacement refs, which could give commits parents that
      # remote main lacks, and never fetch missing objects on their own.
      @history_env = @env.merge('GIT_GRAFT_FILE' => File::NULL, 'GIT_NO_REPLACE_OBJECTS' => '1',
                                'GIT_NO_LAZY_FETCH' => '1')
    end

    def version = @name[NAME, :version]

    def check_version(version)
      refuse "candidate #{@name} does not match version #{version}" unless self.version == version
    end

    # Compares with the checkout's version, read without running its code, before slow checks run.
    def check_checkout_version
      check_version(Shaka::Install::Version.read(File.join(@root, 'skills/shaka/lib/shaka/version.rb')))
    rescue ArgumentError => e
      refuse "checkout version: #{e.message}"
    end

    # The tag must name the commit, and remote main must contain that commit. Without `fetch`, a
    # remote main commit this checkout lacks is refused instead of fetched, so the check writes nothing.
    def check(commit, fetch: true)
      tagged = remote_tag(@name)
      refuse "remote candidate tag #{@name} is missing or not annotated" unless tagged
      refuse "candidate tag #{@name} names #{tagged}, not #{commit}" unless tagged == commit
      # A shallow history can hide the path from the candidate to main's tip, and a partial clone can
      # fetch objects during a dry run on Git versions that ignore GIT_NO_LAZY_FETCH.
      refuse 'the release checkout is shallow; run git fetch --unshallow and rerun' if
        git('rev-parse', '--is-shallow-repository').strip == 'true'
      refuse 'the release checkout is a partial clone; release from a full clone' if partial_clone?
      refuse "candidate #{@name} is not on remote main" unless
        git?('merge-base', '--is-ancestor', commit, main_tip(fetch))
    end

    # The commit an annotated tag on the remote names, or nil when there is no such annotated tag.
    def remote_tag(name)
      refs = git('ls-remote', REMOTE, "refs/tags/#{name}", "refs/tags/#{name}^{}").lines.to_h { it.split.reverse }
      refs["refs/tags/#{name}^{}"]
    end

    private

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

    # Git treats a checkout as partial when it sets extensions.partialClone or marks a remote as a
    # promisor. Git's own boolean parsing reads every spelling of a true promisor value.
    def partial_clone?
      return true if git?('config', '--get', 'extensions.partialClone')

      promisors, = Open3.capture2(@env, 'git', '-C', @root, 'config', '--type=bool', '--get-regexp',
                                  '^remote\\..*\\.promisor$')
      promisors.lines.any? { it.split.last == 'true' }
    end

    def git(*) = run!(@env, 'git', '-C', @root, *)
    def git?(*) = system(@history_env, 'git', '-C', @root, *, out: File::NULL, err: File::NULL)
  end
end
