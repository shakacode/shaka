# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'skills_used'

module Shaka
  # Checks each skills_used revision against the skill installed here, so an agent's account is not the only
  # record of which version ran. Advisory: a revision it cannot check publishes as the agent reported it.
  # The records stay as supplied, because companion results find their row by its source and revision.
  class SkillRevisions
    UNKNOWN = 'UNKNOWN'
    # A mismatch never names the installed repository, because it may be private.
    PROBLEMS = {
      source: 'the installed skill comes from a different repository than source names',
      copies: 'the checkouts installed here that match source hold different versions',
      revision: 'the skill at that revision is missing or differs from the one installed here',
      unpublished: 'no commit on an origin branch holds the installed files, or Git could not read them'
    }.freeze

    # Returns the content with the matches recorded, then the notes for the agent.
    def self.resolve(content, git:, home: Dir.home)
      new(git:, home:).resolve(content)
    end

    def initialize(git:, home:)
      @git = git
      @home = home
      @problems = []
    end

    def resolve(content)
      records = @git ? Array(content['skills_used']).reject { |record| SkillsUsed.shaka?(record) } : []
      matched = records.map { |record| record.slice(*SkillsUsed::IDENTITY) }.uniq
                       .to_h { |record| [record, commit(record)] }.compact
      [content.merge(SkillsUsed::MATCHED => matched), @problems.empty? ? {} : { 'skill_revisions' => @problems }]
    end

    private

    def commit(record)
      copies = InstalledSkill.find(record['name'], git: @git, home: @home)
      return if copies.empty?

      copies.select! { |copy| copy.from?(record['source']) }
      return problem(record, :source) if copies.empty?

      record['revision'] == UNKNOWN ? filled(record, copies) : confirmed(record, copies)
    end

    def confirmed(record, copies)
      copies.any? { |copy| copy.same_at?(record['revision']) } ? record['revision'] : problem(record, :revision)
    end

    def filled(record, copies)
      commits = copies.map(&:last_change).uniq
      return problem(record, commits.first ? :copies : :unpublished) unless commits.one? && commits.first

      commits.first
    end

    def problem(record, kind)
      @problems << { 'skill' => record['name'], 'revision' => record['revision'], 'problem' => PROBLEMS.fetch(kind) }
      nil
    end
  end
end
