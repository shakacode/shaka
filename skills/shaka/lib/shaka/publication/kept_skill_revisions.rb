# frozen_string_literal: true

require 'cgi'
require_relative 'installed_skill'
require_relative 'managed_region'
require_relative 'provenance_history'
require_relative 'skills_used'
require_relative 'text'
require_relative 'timeline_steps'

module Shaka
  # Keeps a skill revision the PR already shows when an update supplies UNKNOWN for the same use. Agents retype
  # the list at every publication, and a summarized chat had erased revisions published earlier (issue #1797).
  module KeptSkillRevisions
    UNKNOWN = 'UNKNOWN'
    WITHHELD = 'WITHHELD'
    USE = %w[name source phase].freeze
    COLUMNS = %w[name source revision phase].freeze
    HEADING = "<summary>#{SkillsUsed::SUMMARY}</summary>".freeze

    # records render; kept lists the ones that took a published revision.
    Result = Data.define(:records, :kept)

    module_function

    # The records' shape must already be valid; SkillsUsed checks it. found lists what InstalledRevisions read.
    def resolve(pull, records, found: nil)
      records = records.map { |record| SkillsUsed.reported(record) }
      rows = published(pull)
      open = unresolved(pull, records)
      kept = []
      resolved = records.map do |record|
        revision = revision_for(record, rows, records) if record['revision'] == UNKNOWN
        next record.merge('revision' => revision).tap { kept << it } if revision

        open.include?(record) ? installed(record, found) : record
      end
      Result.new(records: resolved, kept:)
    end

    # The uses an installed copy may fill: no revision reported or kept, a named repository, no other revision
    # published for the same use, and the skill not withheld in any row, here or on the PR.
    def unresolved(pull, records)
      records = records.map { |record| SkillsUsed.reported(record) }
      entries = table(pull)
      rows = published(pull)
      records.select do |record|
        unreported?(record) && !revision_for(record, rows, records) &&
          !withheld?(record, records + entries) && !shown?(record, entries)
      end
    end

    def unreported?(record)
      record['revision'] == UNKNOWN && !SkillsUsed.shaka?(record) && InstalledSkill::SOURCE.match?(record['source'])
    end

    def withheld?(record, entries)
      entries.any? { |entry| entry['name'].casecmp?(record['name']) && entry['revision'].to_s.strip == WITHHELD }
    end

    # A repeated use keeps no revision, and a newer installed commit must not take the place of the one published.
    def shown?(record, entries) = uses(entries, record).any? { |entry| entry['revision'].to_s.strip != UNKNOWN }

    def installed(record, found)
      match = Array(found).find { |row| row.slice('name', 'source') == record.slice('name', 'source') }
      match ? record.merge('revision' => "#{match['revision']} #{SkillsUsed::INSTALLED}") : record
    end

    def note(pull, records)
      kept = resolve(pull, SkillsUsed.new(records).checked).kept
      kept.empty? ? {} : { 'skill_revisions_kept' => kept.map { |record| record.slice(*COLUMNS) } }
    end

    # Only one row on each side is surely the same use. With more, a guess could credit a revision to a new
    # use, or bring back one an agent withheld, so those stay as supplied.
    def revision_for(record, rows, records)
      published = uses(rows, record)
      return unless published.one? && uses(records, record).one?

      revision = published.first['revision'].to_s.strip
      revision unless ['', UNKNOWN].include?(revision)
    end

    def uses(entries, record) = entries.select { |entry| entry.slice(*USE) == record.slice(*USE) }

    # A fork author can edit the body, so a fork's rows are never carried, as with provenance. The generated
    # table follows the provenance marker, which skips an example of it quoted in the summary or evidence.
    def published(pull) = pull && TimelineSteps.same_repository?(pull) ? table(pull) : []

    def table(pull)
      return [] unless pull

      generated = Publishing.managed_region(pull['body']).to_s.split(ProvenanceHistory::PREFIX, 2)[1].to_s
      section = generated.split(HEADING, 2)[1].to_s
      rows(section.lstrip.lines(chomp: true).take_while { |line| line.start_with?('| ') })
    end

    def rows(lines)
      return [] if lines.empty?

      header, _rule, *rows = lines
      columns = cells(header).map { |title| title == 'Skill' ? 'name' : title.downcase }
      rows.map { |row| columns.zip(cells(row)).to_h.slice(*COLUMNS) }
    end

    # Within a cell a pipe is always escaped, so only a column break has a space on both sides.
    def cells(line)
      line.delete_prefix('| ').delete_suffix(' |').split(' | ', -1)
          .map { |cell| CGI.unescapeHTML(PublicationText.table_cell_text(cell)) }
    end

    private_class_method :installed, :unreported?, :withheld?, :shown?, :revision_for, :uses, :published, :table,
                         :rows, :cells
  end
end
