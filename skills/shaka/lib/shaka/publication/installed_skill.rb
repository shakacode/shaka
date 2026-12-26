# frozen_string_literal: true

require 'digest'
require 'find'
require_relative '../doctor/bounded_command'
require_relative '../error'
require_relative '../git_origin'
require_relative '../install/checkout_git'
require_relative '../install/locations'

module Shaka
  # One skill folder installed from a GitHub checkout. It hashes the files on disk itself instead of asking Git
  # whether they changed: Git can hide edits, and answering can run the checkout's own filters.
  class InstalledSkill
    FOLDERS = [*Install::Locations::HOSTS.values, '.gemini/config/skills'].uniq.freeze
    NAME = /\A(?!\.)[\w.-]+\z/
    COMMIT = /\A\h{7,40}\z/
    SOURCE = %r{\A(?:https://github\.com/)?([\w.-]+/[\w.-]+?)(?:\.git)?(?:/.*)?\z}
    GITHUB = %r{\A(?:https?|ssh)://github\.com/(.+)\z}
    # The origin, and any setting that marks a partial clone, where reading history can download objects.
    CONFIG = '^(remote\.origin\.url|remote\..*\.(promisor|partialclonefilter)|extensions\.partialclone)$'
    NOT_SKILL_FILES = %r{\A\.git(/|\z)|(\A|/)\.DS_Store\z}
    # A replacement character stands for a file name Git could not give as text, so it names no file here.
    BLOB = /\A(100644|100755) blob (\h{40})\t([^\uFFFD]+)\z/
    # A local replacement would show another commit's files under a commit's name.
    AS_COMMITTED = { 'GIT_NO_REPLACE_OBJECTS' => '1' }.freeze
    # A larger file is not read into memory, so its skill matches nothing.
    LARGEST = 10 * 1024 * 1024
    # On Windows NONBLOCK aliases WRONLY. On POSIX it keeps a replacement pipe from blocking open.
    READ_FLAGS = File::RDONLY | File::BINARY | (File::ALT_SEPARATOR ? 0 : File::NONBLOCK)

    # Each distinct Git-backed copy the coding agents' personal skill folders hold under this name.
    def self.find(name, git:, home:, deadline:)
      remaining(deadline)
      return [] unless name.is_a?(String) && NAME.match?(name)

      FOLDERS.filter_map { |folder| real_path(File.join(home, folder, name)) }.uniq
             .map { |path| new(path, git:, deadline:) }.select(&:repository)
    end

    def self.real_path(path)
      File.realpath(path) if File.file?(File.join(path, 'SKILL.md'))
    rescue SystemCallError
      nil
    end
    private_class_method :real_path

    def self.remaining(deadline)
      seconds = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
      throw :skill_timeout unless seconds.positive?

      seconds
    end

    def initialize(path, git:, deadline:)
      @deadline = deadline
      @path = path
      @git = git
    end

    # OWNER/REPO on GitHub, or nil for a folder Git does not track, a partial clone, or another origin.
    def repository
      return @repository if defined?(@repository)

      url = answer('config', '--get-regexp', CONFIG)[/\Aremote\.origin\.url (\S+)\z/, 1]
      @repository = (GitOrigin.canonical_url(url)[GITHUB, 1] if url && !tree('HEAD').empty?)
    rescue Error
      @repository = nil
    end

    def from?(source) = source[SOURCE, 1]&.casecmp?(repository) || false

    # The commit that last changed this skill, which stays the same while other skills in its checkout move on.
    def last_change
      commit = answer('log', '-1', '--no-show-signature', '--format=%H', '--', '.')
      commit if same_at?(commit)
    end

    # Whether the commit holds exactly the files installed here.
    def same_at?(revision)
      return false unless COMMIT.match?(revision)

      held = blobs(tree(commit_id(revision)))
      held.any? && held.keys.sort == paths && held.all? { |path, (mode, id)| blob?(full(path), mode, id) }
    rescue SystemCallError, ArgumentError, EncodingError # The last two come from a file name that is not valid text.
      false
    end

    private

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

    def paths
      files = []
      Find.find(@path, ignore_error: false) do |file|
        self.class.remaining(@deadline)
        path = file.delete_prefix("#{@path}/")
        Find.prune if NOT_SKILL_FILES.match?(path)
        files << path unless File.lstat(file).directory?
      end
      files.sort
    end

    # Anything but a link or a regular file, such as a pipe that would never finish reading, matches nothing.
    def blob?(file, mode, id)
      self.class.remaining(@deadline)
      return false if File.symlink?(file)

      File.open(file, READ_FLAGS) do |io|
        stat = io.stat
        next false unless stat.file? && stat.size <= LARGEST && executable_mode?(stat, mode)

        content = io.read(stat.size + 1).to_s
        content.bytesize == stat.size && hash?(content, id)
      end
    end

    def executable_mode?(stat, mode)
      File::ALT_SEPARATOR || stat.mode.anybits?(0o100) == (mode == '100755')
    end

    def hash?(content, id) = Digest::SHA1.hexdigest("blob #{content.bytesize}\0#{content}") == id

    def full(path) = File.join(@path, path)

    def answer(*) = read(*).strip

    # Git's output, or an empty string when it fails or takes too long.
    def read(*)
      output, _error, success = Doctor::BoundedCommand.new(timeout: self.class.remaining(@deadline)).call(
        [Install::CheckoutGit.environment.merge(AS_COMMITTED), @git, '-C', @path, *]
      )
      self.class.remaining(@deadline)
      success ? output : ''
    rescue SystemCallError
      ''
    end
  end
end
