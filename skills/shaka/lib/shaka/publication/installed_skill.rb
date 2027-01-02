# frozen_string_literal: true

require_relative '../doctor/bounded_command'
require_relative '../error'
require_relative '../git_origin'
require_relative '../install/checkout_git'
require_relative '../install/locations'
require_relative 'installed_skill_files'

module Shaka
  # One skill folder installed from a GitHub checkout. It hashes the files on disk itself instead of asking Git
  # whether they changed: Git can hide edits, and answering can run the checkout's own filters.
  class InstalledSkill
    include InstalledSkillFiles

    FOLDERS = [*Install::Locations::HOSTS.values, '.gemini/config/skills'].uniq.freeze
    NAME = /\A(?!\.)[\w.-]+\z/
    COMMIT = /\A\h{7,40}\z/
    SOURCE = %r{\A(?:https://github\.com/)?([\w.-]+/[\w.-]+?)(?:\.git)?(?:/.*)?\z}
    GITHUB = %r{\A(?:https?|ssh)://github\.com/(.+)\z}
    # The origin, and any setting that marks a partial clone, where reading history can download objects.
    CONFIG = '^(remote\.origin\.url|remote\..*\.(promisor|partialclonefilter)|extensions\.partialclone)$'
    # A replacement character stands for a file name Git could not give as text, so it names no file here.
    BLOB = /\A(100644|100755) blob (\h{40})\t([^\uFFFD]+)\z/
    # A local replacement would show another commit's files under a commit's name.
    AS_COMMITTED = { 'GIT_NO_REPLACE_OBJECTS' => '1' }.freeze

    # Each distinct Git-backed copy the coding agents' personal skill folders hold under this name.
    def self.find(...) = copies(...).select(&:repository)

    # Those and the copies no GitHub checkout holds.
    def self.copies(name, git:, home:, remaining:)
      return [] unless name.is_a?(String) && NAME.match?(name)

      FOLDERS.filter_map { |folder| real_path(File.join(home, folder, name), remaining) }.uniq
             .map { |path| new(path, git:, remaining:) }
    end

    def self.real_path(path, remaining)
      remaining.call
      return unless File.file?(File.join(path, 'SKILL.md'))

      remaining.call
      File.realpath(path)
    rescue SystemCallError
      nil
    end
    private_class_method :real_path

    def initialize(path, git:, remaining:)
      @remaining = remaining
      @path = path
      @git = git
      @repository = read_repository
    end

    attr_reader :repository

    def from?(source) = source[SOURCE, 1]&.casecmp?(repository) || false

    # Whether the commit holds exactly the files installed here.
    def same_at?(revision)
      return false unless COMMIT.match?(revision)

      held = blobs(tree(commit_id(revision)))
      held.any? && held.keys.sort == paths && held.all? { |path, (mode, id)| blob?(full(path), mode, id) }
    rescue SystemCallError, ArgumentError, EncodingError # The last two come from a file name that is not valid text.
      false
    end

    # The checked-out commit, when it holds exactly these files and a branch fetched from origin contains it. Another
    # commit is not returned: nobody could look it up in the repository the revision is published for.
    def published_commit
      return unless repository

      commit = answer('rev-parse', '--verify', '--quiet', 'HEAD^{commit}')
      commit if same_at?(commit) && answer('rev-list', '-n1', '--count', commit, '--not', '--remotes=origin') == '0'
    end

    private

    def read_repository
      origins = answer('config', '--get-regexp', CONFIG).lines(chomp: true).map do |line|
        url = line[/\Aremote\.origin\.url (\S+)\z/, 1]
        GitOrigin.canonical_url(url)[GITHUB, 1] if url
      end
      return if origins.include?(nil)

      origins.uniq!(&:downcase)
      origins.first if origins.size == 1 && !tree('HEAD').empty?
    rescue Error
      nil
    end

    # The full ID of the commit a revision abbreviates, or nil when Git read it as something else, such as a branch.
    def commit_id(revision)
      commit = answer('rev-parse', '--verify', '--quiet', "#{revision}^{commit}")
      commit if commit.start_with?(revision.downcase)
    end

    def tree(commit) = commit ? answer('rev-parse', '--verify', '--quiet', "#{commit}:./") : ''

    # { path => [mode, blob ID] } for every file under a tree, or nothing when any row is unexpected.
    def blobs(tree)
      return {} if tree.empty?

      rows = read('ls-tree', '-r', '-z', '--full-tree', tree).split("\0").map { |row| BLOB.match(row) }
      rows.all? ? rows.to_h { |row| [row[3], [row[1], row[2]]] } : {}
    end

    def answer(*) = read(*).strip

    # Git's output, or an empty string when it fails or takes too long.
    def read(*)
      output, _error, success = Doctor::BoundedCommand.new(timeout: @remaining.call).call(
        [Install::CheckoutGit.environment.merge(AS_COMMITTED), @git, '-C', @path, *]
      )
      @remaining.call
      success ? output : ''
    rescue SystemCallError
      ''
    end
  end
end
