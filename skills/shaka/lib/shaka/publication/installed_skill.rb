# frozen_string_literal: true

require 'digest'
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
    BLOB = /\A(\d{6}) blob (\h{40})\t([^\uFFFD]+)\z/
    LINK = '120000'
    # A local replacement would show another commit's files under a commit's name.
    AS_COMMITTED = { 'GIT_NO_REPLACE_OBJECTS' => '1' }.freeze
    TIMEOUT = 5
    # A larger file is not read into memory, so its skill matches nothing.
    LARGEST = 10 * 1024 * 1024

    # Each distinct Git-backed copy the coding agents' personal skill folders hold under this name.
    def self.find(name, git:, home:)
      return [] unless name.is_a?(String) && NAME.match?(name)

      FOLDERS.filter_map { |folder| real_path(File.join(home, folder, name)) }.uniq
             .map { |path| new(path, git:) }.select(&:repository)
    end

    def self.real_path(path)
      File.realpath(path) if File.file?(File.join(path, 'SKILL.md'))
    rescue SystemCallError
      nil
    end
    private_class_method :real_path

    def initialize(path, git:)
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
      found = Dir.glob('**/*', File::FNM_DOTMATCH, base: @path).grep_v(NOT_SKILL_FILES)
      found.select { |path| File.symlink?(full(path)) || !File.directory?(full(path)) }.sort
    end

    # Git stores a link as its target. Git for Windows checks text out with CRLF line endings; like Git, a NUL marks
    # a file as binary, where a changed line ending is an edit. Anything but a link or a regular file, such as a
    # pipe that would never finish reading, matches nothing.
    def blob?(file, mode, id)
      return File.symlink?(file) && hash?(File.readlink(file).b, id) if mode == LINK
      return false if File.symlink?(file) || !File.file?(file) || File.size(file) > LARGEST

      content = File.binread(file)
      hash?(content, id) || hash?(unix_text(content), id)
    end

    # A checkout converts every line ending, so a mix of both kinds is an edit.
    def unix_text(content)
      content.include?("\0") || content.match?(/(?<!\r)\n/n) ? content : content.gsub("\r\n", "\n")
    end

    def hash?(content, id) = Digest::SHA1.hexdigest("blob #{content.bytesize}\0#{content}") == id

    def full(path) = File.join(@path, path)

    def answer(*) = read(*).strip

    # Git's output, or an empty string when it fails or takes too long.
    def read(*)
      output, _error, success = Doctor::BoundedCommand.new(timeout: TIMEOUT).call(
        [Install::CheckoutGit.environment.merge(AS_COMMITTED), @git, '-C', @path, *]
      )
      success ? output : ''
    rescue SystemCallError
      ''
    end
  end
end
