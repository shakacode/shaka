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
    # The reason ends the description's first line, so it stays one short phrase.
    LIMIT = 100

    private

    # A published gap stays until `false` clears it; a new reason replaces the old one.
    def with_implementation_gap(reports)
      saved, reports = reports.partition { |report| report['identity'] == IDENTITY }
      value = @spec['implementation_gap']
      return reports if value == false

      @gap_reason = value.nil? ? saved.first&.fetch('note') : gap_reason(value)
      @gap_reason || saved.any? ? reports << gap_entry : reports
    end

    def gap_entry
      column = UsageColumnCheck::KEYS.to_h { |key| [key, 'UNKNOWN'] }.merge('label' => LABEL)
      record_entry(IDENTITY.merge('columns' => [column], 'note' => @gap_reason))
    end

    def gap_reason(value)
      text = UsagePricing.checked(value) if value.is_a?(String)
      return text if text && !text.match?(/[\r\n]/) && text.length <= LIMIT

      raise Error, "Publication usage implementation_gap must be one line of at most #{LIMIT} characters saying " \
                   'what is not counted, or false once every part is counted.'
    end

    # Says whether the total holds some of the implementation cost or none of it.
    def missing_implementation(columns)
      return if implementation_counted?(columns)

      some = columns.any? do |column|
        column['contribution'] == 'implementation' && UsageRows::AMOUNT.match?(column['usd'])
      end
      ["#{'some ' if some}implementation cost not counted", @gap_reason].compact.join(': ')
    end
  end
end
