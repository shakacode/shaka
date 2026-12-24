# frozen_string_literal: true

require 'open3'
require_relative '../error'
require_relative '../git_origin'
require_relative '../install/checkout_git'
require_relative '../install/locations'

module Shaka
  # One skill folder installed from a GitHub checkout, read without changing that checkout.
  class InstalledSkill
    FOLDERS = [*Install::Locations::HOSTS.values, '.gemini/config/skills'].uniq.freeze
    NAME = /\A(?!\.)[\w.-]+\z/
    COMMIT = /\A\h{7,40}\z/
    SOURCE = %r{\A(?:https://github\.com/)?([\w.-]+/[\w.-]+?)(?:\.git)?(?:/.*)?\z}
    GITHUB = %r{\A(?:https?|ssh)://github\.com/(.+)\z}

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

    # OWNER/REPO on GitHub, or nil for a folder Git does not track or that has another origin.
    def repository
      return @repository if defined?(@repository)

      origin = read('config', '--get', 'remote.origin.url') if tree('HEAD')
      @repository = origin && GitOrigin.canonical_url(origin)[GITHUB, 1]
    rescue Error
      @repository = nil
    end

    def from?(source) = source[SOURCE, 1]&.casecmp?(repository) || false

    # A failed read counts as edited, so a checkout Git cannot describe is never reported as matching.
    def edited? = read('status', '--porcelain', '--', '.') != ''

    # The commit that last changed this skill, which stays the same while other skills in its checkout move on.
    def last_change = read('log', '-1', '--format=%H', '--', '.')

    # Whether the skill's files at a commit are the installed ones, however the checkout has moved since.
    def same_at?(revision) = COMMIT.match?(revision) && tree(revision) == tree('HEAD')

    private

    def tree(revision) = read('rev-parse', '--verify', '--quiet', "#{revision}:./")

    def read(*)
      output, _error, status = Open3.capture3(Install::CheckoutGit.environment, @git, '--no-optional-locks',
                                              '-c', 'core.fsmonitor=false', '-C', @path, *)
      output.strip if status.success?
    rescue SystemCallError
      nil
    end
  end
end
