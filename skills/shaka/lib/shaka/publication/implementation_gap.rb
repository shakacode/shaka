# frozen_string_literal: true

require_relative '../error'
require_relative 'usage_pricing'
require_relative 'usage_rows'

module Shaka
  # Keeps the task owner's word that some implementation work has no usage report, so a fully
  # priced table cannot read as the PR's whole cost.
  module ImplementationGap
    # No reader uses this host, so no measured report can replace the gap when a description is republished.
    IDENTITY = { 'host' => 'uncounted', 'contribution' => 'implementation', 'complete' => false, 'responses' => [],
                 'commits' => [], 'sources' => [], 'from' => 'UNKNOWN', 'to' => 'UNKNOWN' }.freeze
    LABEL = 'Uncounted implementation work'
    # The reason sits inside the cost line, which Shaka edits later, and alone in the pricing notes. Plain
    # words keep it from adding a ` · ` field to that line or opening Markdown.
    REASON = %r{\A[[:alnum:]][[:alnum:] .,;:'()/+&%#_-]{0,99}\z}

    private

    # A published gap stays until `false` clears it; a new reason replaces the old one.
    def with_implementation_gap(reports)
      saved, reports = reports.partition { |report| report['identity'] == IDENTITY }
      return reports if @spec['implementation_gap'] == false

      @gap_reason = declared_reason(saved.first)
      @gap_reason || saved.any? ? reports << gap_entry : reports
    end

    # A saved reason is checked again, since anyone with write access can edit the PR body.
    def declared_reason(saved)
      value = @spec['implementation_gap'] || saved&.fetch('note')
      value && gap_reason(value)
    end

    def gap_entry
      column = UsageColumnCheck::KEYS.to_h { |key| [key, 'UNKNOWN'] }.merge('label' => LABEL)
      record_entry(IDENTITY.merge('columns' => [column], 'note' => @gap_reason))
    end

    def gap_reason(value)
      text = value.strip if value.is_a?(String)
      return text if text&.match?(REASON)

      raise Error, 'Publication usage implementation_gap must be false, or a plain reason of at most 100 letters, ' \
                   "digits, spaces and .,;:'()/+&%#_- characters."
    end

    def missing_implementation(columns)
      return if implementation_counted?(columns)

      [uncounted(columns), @gap_reason].compact.join(': ')
    end

    # Shared planning can include implementation, so its cost is never called uncounted.
    def uncounted(columns)
      priced = columns.select { |column| UsageRows::AMOUNT.match?(column['usd']) }.map { it['contribution'] }
      return 'some implementation cost not counted' if priced.include?('implementation')
      return 'implementation cost not reported separately' if priced.include?('shared-planning')

      'implementation cost not counted'
    end
  end
end
