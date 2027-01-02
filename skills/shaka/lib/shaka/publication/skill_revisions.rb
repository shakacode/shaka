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

    # The label stays with the revision when a later update keeps it, so the row never reads as the agent's account.
    def self.fill(records, found)
      records.map do |record|
        match = Array(found).find { |row| row.slice('name', 'source') == record.slice('name', 'source') }
        next record unless match && record['revision'] == UNKNOWN

        record.merge('revision' => "#{match['revision']} #{SkillsUsed::INSTALLED}")
      end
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
      Array(records).reject { |record| record['revision'] == WITHHELD || SkillsUsed.shaka?(record) }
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

    # Copies at different commits leave the revision unknown, because either could be the one that was used.
    def found(record, remaining)
      copies = InstalledSkill.find(record['name'], git: @git, home: @home, remaining:)
      commits = copies.select { |copy| copy.from?(record['source']) }.map(&:published_commit).uniq
      Found.new(record['name'], record['source'], commits.first[0, SHOWN]) if commits.one? && commits.first
    end

    def note(record, problem) = record.merge('problem' => problem)
  end
end
