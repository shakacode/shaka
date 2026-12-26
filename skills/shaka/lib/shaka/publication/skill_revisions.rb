# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'skills_used'

module Shaka
  # Checks each skills_used revision against the skill installed here, so an agent's account is not the only
  # record of which version ran. Advisory: it never changes a record or stops publication. It tells only the
  # agent about a commit it found, because UNKNOWN may be keeping a private one off the pull request.
  class SkillRevisions
    # JSON keys are strings, so even a preview under an older CLI cannot supply this evidence.
    MATCHED = :skill_revisions_matched
    TIMEOUT = 2
    UNKNOWN = 'UNKNOWN'
    SOURCE = 'the installed skill comes from a different repository than source names'
    DIFFERS = 'the installed files do not match that revision, for example because line endings were ' \
              'converted, or Shaka could not read it'
    UNCONFIRMED = 'Shaka could not confirm one commit for the files installed here'
    FOUND = 'the installed skill is at the commit in installed_revision; supply it if you loaded that copy and the ' \
            'commit is public'

    # Returns the content with the matches recorded, then the notes for the agent.
    def self.resolve(content, git:, home: Dir.home)
      new(git:, home:).resolve(content)
    end

    def self.within_limit(content, github, pull)
      rendered = yield content
      return rendered if Array(content[MATCHED]).empty? || github.description_fits?(pull, rendered)

      yield content.except(MATCHED)
    end

    def initialize(git:, home:)
      @git = git
      @home = home
    end

    def resolve(content)
      results = @git ? checked(content['skills_used']) : []
      matched, notes = results.partition { |result| result.is_a?(Array) }
      [content.merge(MATCHED => matched.uniq), notes.empty? ? {} : { 'skill_revisions' => notes }]
    end

    private

    # A stalled checkout spends the remaining budget once. Keep only completed results.
    def checked(records)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
      results = []
      catch(:skill_timeout) do
        identities(records).each do |record|
          result = check(record, deadline)
          InstalledSkill.remaining(deadline)
          results << result if result
        end
      end
      results
    end

    # One check covers a skill reported for several phases.
    def identities(records)
      Array(records).reject { |record| SkillsUsed.shaka?(record) }
                    .map { |record| record.slice('name', 'source', 'revision') }.uniq
    end

    # A [name, source, revision] match, a note for the agent, or nil when no installed copy can be read.
    def check(record, deadline)
      copies = InstalledSkill.find(record['name'], git: @git, home: @home, deadline:)
      return if copies.empty?

      copies.select! { |copy| copy.from?(record['source']) }
      return note(record, SOURCE) if copies.empty?
      return found(record, copies) if record['revision'] == UNKNOWN

      supplied(record, copies)
    end

    def supplied(record, copies)
      match = copies.find { |copy| copy.same_at?(record['revision']) }
      return [record['name'], match.repository, record['revision']] if match

      note(record, DIFFERS)
    end

    def found(record, copies)
      commits = copies.map(&:last_change).uniq
      return note(record, UNCONFIRMED) unless commits.size == 1 && commits.first

      note(record, FOUND).merge('installed_revision' => commits.first)
    end

    def note(record, problem) = record.merge('problem' => problem)
  end
end
