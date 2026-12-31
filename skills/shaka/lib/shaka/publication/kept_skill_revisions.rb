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
    COLUMNS = %w[name source revision phase contribution].freeze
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

    # One listed use takes the single published revision. When an update lists several, only a
    # contribution no other record shares says which one was published; the rest may be new uses.
    def revision_for(record, rows, records)
      revision = only_revision(uses(rows, record, USE)) if uses(records, record, USE).one?
      same = [*USE, 'contribution']
      revision ||= only_revision(uses(rows, record, same)) if uses(records, record, same).one?
      revision if revision && unclaimed?(record.merge('revision' => revision), rows, records)
    end

    # A record that still names the revision accounts for one published row, even when its wording changed.
    def unclaimed?(kept, rows, records)
      named = [*USE, 'revision']
      uses(rows, kept, named).size > uses(records, kept, named).size
    end

    def uses(entries, record, fields) = entries.select { |entry| entry.slice(*fields) == record.slice(*fields) }

    def only_revision(rows)
      revisions = rows.map { |row| row['revision'].to_s.strip }.uniq
      revisions.first if revisions.one? && !['', UNKNOWN].include?(revisions.first)
    end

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

    private_class_method :revision_for, :unclaimed?, :uses, :only_revision, :published, :records, :cells
  end
end
