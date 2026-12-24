# frozen_string_literal: true

require_relative 'installed_skill'
require_relative 'skills_used'

module Shaka
  # Checks each skills_used revision against the skill installed here, so an agent's account is not the only
  # record of which version ran. Advisory: a revision it cannot check publishes as the agent reported it.
  class SkillRevisions
    MATCHED = 'skill_revisions_matched'
    UNKNOWN = 'UNKNOWN'
    # A mismatch never names the installed repository, because it may be private.
    PROBLEMS = {
      source: 'the installed skill comes from a different repository than source names. Correct source, or keep ' \
              'the revision UNKNOWN when that repository is private.',
      copies: 'more than one checkout installed here matches source. Supply the revision you loaded.',
      edited: 'the installed skill has uncommitted changes, so no commit describes it.',
      revision: 'the skill at that revision is missing or differs from the one installed here. Keep it if you ' \
                'loaded that commit before an update. Otherwise use UNKNOWN so Shaka fills it in.'
    }.freeze

    # Returns the content with revisions filled in and the matches recorded, then the notes for the agent.
    def self.resolve(content, git:, home: Dir.home)
      new(content, git:, home:).resolve
    end

    def initialize(content, git:, home:)
      @content = content
      @git = git
      @home = home
      @matched = []
      @problems = []
    end

    def resolve
      records = Array(@content['skills_used']).map { |record| SkillsUsed.shaka?(record) ? record : checked(record) }
      content = @content.merge(MATCHED => @matched.uniq)
      content['skills_used'] = records if @content['skills_used']
      content['companion_results'] = companions(records) if @content['companion_results'].is_a?(Array)
      [content, @problems.empty? ? {} : { 'skill_revisions' => @problems.uniq }]
    end

    private

    def checked(record)
      copies = @git ? InstalledSkill.find(record['name'], git: @git, home: @home) : []
      return record if copies.empty?

      matching = copies.select { |copy| copy.from?(record['source']) }
      return problem(record, matching.empty? ? :source : :copies) unless matching.one?

      compared(record, matching.first)
    end

    def compared(record, copy)
      return problem(record, :edited) if copy.edited?

      revision = record['revision']
      revision = copy.last_change if revision == UNKNOWN
      return problem(record, :revision) unless revision && copy.same_at?(revision)

      @matched << [record['name'], revision]
      record.merge('revision' => revision)
    end

    def problem(record, kind)
      @problems << { 'skill' => record['name'], 'revision' => record['revision'], 'problem' => PROBLEMS.fetch(kind) }
      record
    end

    # A companion result can name its Skills used row by revision, so it follows a revision filled in above.
    def companions(records)
      filled = Array(@content['skills_used']).zip(records).reject { |before, after| before == after }
      @content['companion_results'].map do |entry|
        pair = filled.find { |before, _| names?(entry, before) }
        pair ? entry.merge('revision' => pair.last['revision']) : entry
      end
    end

    def names?(entry, record)
      entry.is_a?(Hash) && entry['skill'] == record['name'] && entry['revision'] == record['revision'] &&
        [nil, record['source']].include?(entry['source'])
    end
  end
end
