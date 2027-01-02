# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'skills_used'

module Shaka
  # Compare supplied revisions with installed files without changing the agent's records.
  class SkillRevisions
    # JSON keys are strings, so even a preview under an older CLI cannot supply this evidence.
    MATCHED = :skill_revisions_matched
    # What InstalledRevisions read for uses reported without a revision.
    FOUND = :skill_revisions_found
    TIMEOUT = 2
    UNKNOWN = 'UNKNOWN'
    # UNKNOWN has no revision to check, and WITHHELD hides one on purpose.
    UNCHECKED = [UNKNOWN, 'WITHHELD'].freeze
    SOURCE = 'the installed skill comes from a different repository than source names'
    DIFFERS = 'the installed files do not match that revision, for example because line endings were ' \
              'converted, or Shaka could not read it'
    # Returns the content with the matches recorded, then the notes for the agent.
    def self.resolve(content, git:, home: Dir.home)
      new(git:, home:).resolve(content)
    end

    def self.within_limit(content, github, pull)
      rendered = yield content
      return rendered if [MATCHED, FOUND].all? { |key| Array(content[key]).empty? } ||
                         github.description_fits?(pull, rendered)

      yield content.except(MATCHED, FOUND)
    end

    # The seconds left to read installed skills; it throws :skill_timeout once they run out.
    def self.budget
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
      lambda do
        seconds = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        throw :skill_timeout unless seconds.positive?

        seconds
      end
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
      remaining = self.class.budget
      results = []
      catch(:skill_timeout) do
        identities(records).each do |record|
          result = check(record, remaining)
          remaining.call
          results << result if result
        end
      end
      results
    end

    # One check covers a skill reported for several phases.
    def identities(records)
      Array(records).map { |record| SkillsUsed.reported(record) }
                    .reject { |record| UNCHECKED.include?(record['revision']) || SkillsUsed.shaka?(record) }
                    .map { |record| record.slice('name', 'source', 'revision') }.uniq
    end

    # A [name, source, revision] match, a note for the agent, or nil when no installed copy can be read.
    def check(record, remaining)
      copies = InstalledSkill.find(record['name'], git: @git, home: @home, remaining:)
      return if copies.empty?

      copies.select! { |copy| copy.from?(record['source']) }
      return note(record, SOURCE) if copies.empty?

      match = copies.find { |copy| copy.same_at?(record['revision']) }
      return [record['name'], match.repository, record['revision']] if match

      note(record, DIFFERS)
    end

    def note(record, problem) = record.merge('problem' => problem)
  end
end
