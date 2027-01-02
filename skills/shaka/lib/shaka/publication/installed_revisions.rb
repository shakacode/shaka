# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'kept_skill_revisions'
require_relative 'skill_revisions'

module Shaka
  # Reads the revision of a skill the agent reported without one from the installed copy (issue #1797). It runs once
  # the PR is known, so a skill the PR or the agent withholds is never read.
  class InstalledRevisions
    SHOWN = 12
    SOURCE = SkillRevisions::SOURCE
    UNCERTAIN = 'an installed copy has local edits or no Git checkout, or two copies are at different commits'
    UNCONFIRMED = 'GitHub does not show the installed commit on the default branch of source'
    LATE = 'reading the installed skills took too long'

    # Returns the content with the revisions found, then what the agent should know about the others.
    def self.resolve(content, pull, git:, github:, home: Dir.home)
      records = KeptSkillRevisions.unresolved(pull, SkillsUsed.new(content['skills_used']).checked)
      wanted = records.map { |record| record.slice('name', 'source') }.uniq
      return [content, {}] if git.nil? || wanted.empty?

      found, left = new(git:, github:, home:).read(wanted).partition { |row| row['revision'] }
      [content.merge(SkillRevisions::FOUND => found), left.empty? ? {} : { 'skill_revisions_unresolved' => left }]
    end

    def initialize(git:, github:, home:)
      @git = git
      @github = github
      @home = home
    end

    # Each use with its revision or the problem, leaving out a skill that is not installed here.
    def read(wanted)
      remaining = SkillRevisions.budget
      local = wanted.map { |use| [use, catch(:skill_timeout) { installed(use, remaining) } || LATE] }
      local.reject { |_, result| result == :absent }.map do |use, result|
        next use.merge('problem' => result) unless result.is_a?(Array)

        confirmed?(*result) ? use.merge('revision' => result.last[0, SHOWN]) : use.merge('problem' => UNCONFIRMED)
      end
    end

    private

    # [repository, commit] when one unedited commit accounts for every copy that may be the one used.
    def installed(use, remaining)
      copies = InstalledSkill.copies(use['name'], git: @git, home: @home, remaining:)
      possible = copies.reject { |copy| copy.repository && !copy.from?(use['source']) }
      return copies.empty? ? :absent : SOURCE if possible.empty?

      certain(possible) || UNCERTAIN
    end

    def certain(copies)
      commit, *others = copies.map(&:unedited_commit).uniq
      [copies.first.repository, commit] if commit && others.empty?
    end

    # The checkout's own branches cannot show this: its remote may have changed since they were fetched.
    def confirmed?(repository, commit)
      comparison = @github.api("repos/#{repository}/compare/HEAD...#{commit}?per_page=1")
      %w[identical behind].include?(comparison['status'])
    rescue Error
      false
    end
  end
end
