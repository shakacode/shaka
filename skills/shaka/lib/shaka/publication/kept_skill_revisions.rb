# frozen_string_literal: true

require 'cgi'
require_relative 'managed_region'
require_relative 'provenance_history'
require_relative 'skill_revisions'
require_relative 'skills_used'
require_relative 'text'
require_relative 'timeline_steps'

module Shaka
  # Keeps a skill revision the PR already shows when an update supplies UNKNOWN for the same use. Agents retype
  # the list at every publication, and a summarized chat had erased revisions published earlier (issue #1797).
  module KeptSkillRevisions
    UNKNOWN = 'UNKNOWN'
    USE = %w[name source phase].freeze
    COLUMNS = %w[name source revision phase].freeze
    HEADING = "<summary>#{SkillsUsed::SUMMARY}</summary>".freeze

    # records render; kept lists the ones that took a published revision.
    Result = Data.define(:records, :kept)

    module_function

    # The records' shape must already be valid; SkillsUsed checks it. found lists revisions SkillRevisions read from
    # installed copies, used only where the PR shows none.
    def resolve(pull, records, found: nil)
      records = records.map { |record| SkillRevisions.reported(record) }
      rows = published(pull)
      kept = []
      resolved = records.map do |record|
        next record unless record['revision'] == UNKNOWN

        revision = revision_for(record, rows, records)
        next record.merge('revision' => revision).tap { kept << it } if revision

        installed(record, found, records + table(pull))
      end
      Result.new(records: resolved, kept:)
    end

    # The label stays when a later update keeps the revision, so the row never reads as the agent's account. A skill
    # withheld in any row, here or on the PR, may hide this same commit.
    def installed(record, found, entries)
      match = Array(found).find { |row| row.slice('name', 'source') == record.slice('name', 'source') }
      return record if match.nil? || entries.any? { |entry| withheld?(entry, record['name']) }

      record.merge('revision' => "#{match['revision']} #{SkillsUsed::INSTALLED}")
    end

    def withheld?(entry, name) = entry['name'] == name && entry['revision'].to_s.strip == SkillRevisions::WITHHELD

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

    private_class_method :installed, :withheld?, :revision_for, :uses, :published, :table, :rows, :cells
  end
end
