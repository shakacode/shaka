# frozen_string_literal: true

require 'cgi'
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
    USE = %w[name source phase].freeze
    COLUMNS = %w[name source revision phase].freeze
    HEADING = "<summary>#{SkillsUsed::SUMMARY}</summary>".freeze

    # records render; kept lists the ones that took a published revision.
    Result = Data.define(:records, :kept)

    module_function

    # The records' shape must already be valid; SkillsUsed checks it.
    def resolve(pull, records)
      rows = published(pull)
      return Result.new(records:, kept: []) if rows.empty?

      kept = []
      resolved = records.map do |record|
        revision = revision_for(record, rows, records) if record['revision'] == UNKNOWN
        revision ? record.merge('revision' => revision).tap { kept << it } : record
      end
      Result.new(records: resolved, kept:)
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
    def published(pull)
      return [] unless pull && TimelineSteps.same_repository?(pull)

      generated = Publishing.managed_region(pull['body']).to_s.split(ProvenanceHistory::PREFIX, 2)[1].to_s
      section = generated.split(HEADING, 2)[1].to_s
      records(section.lstrip.lines(chomp: true).take_while { |line| line.start_with?('| ') })
    end

    def records(table)
      return [] if table.empty?

      header, _rule, *rows = table
      columns = cells(header).map { |title| title == 'Skill' ? 'name' : title.downcase }
      rows.map { |row| columns.zip(cells(row)).to_h.slice(*COLUMNS) }
    end

    # Within a cell a pipe is always escaped, so only a column break has a space on both sides.
    def cells(line)
      line.delete_prefix('| ').delete_suffix(' |').split(' | ', -1)
          .map { |cell| CGI.unescapeHTML(PublicationText.table_cell_text(cell)) }
    end

    private_class_method :revision_for, :uses, :published, :records, :cells
  end
end
