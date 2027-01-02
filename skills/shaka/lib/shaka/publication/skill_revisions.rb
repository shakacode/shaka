# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'skills_used'

module Shaka
  # Compare supplied revisions with installed files without changing the agent's records.
  class SkillRevisions
    # JSON keys are strings, so even a preview under an older CLI cannot supply this evidence.
    MATCHED = :skill_revisions_matched
    FOUND = :skill_revisions_found
    TIMEOUT = 2
    UNKNOWN = 'UNKNOWN'
    # Hides a revision on purpose, so it is never looked up.
    WITHHELD = 'WITHHELD'
    SHOWN = 12
    SOURCE = 'the installed skill comes from a different repository than source names'
    UNREADABLE = 'Shaka could not tell which commit the installed copy came from, for example because it has local ' \
                 'edits, an unpushed commit, or a second version'
    DIFFERS = 'the installed files do not match that revision, for example because line endings were ' \
              'converted, or Shaka could not read it'
    # A revision read from the installed copy for a use the agent reported without one.
    Found = Data.define(:name, :source, :revision) do
      def to_h = { 'name' => name, 'source' => source, 'revision' => revision }
    end

    # Returns the content with the matches and found revisions recorded, then the notes for the agent.
    def self.resolve(content, git:, home: Dir.home)
      new(git:, home:).resolve(content)
    end

    # Only Shaka writes the installed label, so a copied one reads as the unreported revision it marks.
    def self.reported(record)
      record['revision'].to_s.end_with?(" #{SkillsUsed::INSTALLED}") ? record.merge('revision' => UNKNOWN) : record
    end

    def self.within_limit(content, github, pull)
      rendered = yield content
      return rendered if [MATCHED, FOUND].all? { |key| Array(content[key]).empty? } ||
                         github.description_fits?(pull, rendered)

      yield content.except(MATCHED, FOUND)
    end

    def initialize(git:, home:)
      @git = git
      @home = home
    end

    def resolve(content)
      results = @git ? checked(content['skills_used']) : []
      found, results = results.partition { |result| result.is_a?(Found) }
      matched, notes = results.partition { |result| result.is_a?(Array) }
      [content.merge(MATCHED => matched.uniq, FOUND => found.map(&:to_h)),
       notes.empty? ? {} : { 'skill_revisions' => notes }]
    end

    private

    def budget
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
      lambda do
        seconds = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        throw :skill_timeout unless seconds.positive?

        seconds
      end
    end

    # A stalled checkout spends the remaining budget once. Keep only completed results.
    def checked(records)
      remaining = budget
      results = []
      catch(:skill_timeout) do
        identities(records).each do |record|
          result = record['revision'] == UNKNOWN ? found(record, remaining) : check(record, remaining)
          remaining.call
          results << result if result
        end
      end
      results
    end

    # One check covers a skill reported for several phases.
    def identities(records)
      Array(records).map { |record| self.class.reported(record) }.reject { |record| unchecked?(record) }
                    .map { |record| record.slice('name', 'source', 'revision') }.uniq
    end

    # Without a source there is nothing to look up, and WITHHELD hides a revision on purpose.
    def unchecked?(record)
      record['revision'] == WITHHELD || SkillsUsed.shaka?(record) ||
        (record['revision'] == UNKNOWN && !InstalledSkill::SOURCE.match?(record['source'].to_s))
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

    # A copy Shaka cannot date, or two at different commits, leave the revision unknown: either could be the one used.
    def found(record, remaining)
      copies = possible_copies(record, remaining)
      return if copies.empty?

      commit, *others = copies.map(&:published_commit).uniq
      return note(record, UNREADABLE) unless commit && others.empty?

      Found.new(record['name'], record['source'], commit[0, SHOWN])
    end

    # The copies under this name, without those a checkout shows came from another repository.
    def possible_copies(record, remaining)
      InstalledSkill.copies(record['name'], git: @git, home: @home, remaining:)
                    .reject { |copy| copy.repository && !copy.from?(record['source']) }
    end

    def note(record, problem) = record.merge('problem' => problem)
  end
end
