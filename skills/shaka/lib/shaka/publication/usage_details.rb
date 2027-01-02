# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative '../usage/usage_records'
require_relative 'text'
require_relative 'usage_rows'
require_relative 'usage_pricing'
require_relative 'implementation_gap'

module Shaka
  # Checks each usage column is the flat, single-line record `shaka usage --format json` prints.
  module UsageColumnCheck
    COUNCIL = /\ACouncil R\d+ [0-9a-f]{40} /
    NESTED_GAP = '(nested work omitted) '

    def self.council?(column) = column['label'].match?(COUNCIL)
    def self.nested_gap?(column) = council?(column) && column['label'].include?(NESTED_GAP)

    KEYS = %w[label provider model routed effort credits usd input cached_input output reasoning_output
              cache_writes].freeze

    private

    # A legacy aggregate cannot be split into individual prices. Keep its estimate and
    # the hidden records so later refreshes can reconcile them when coverage improves.
    def counted_columns
      council, ordinary = @reports.partition { |report| report['columns'].any? { |c| UsageColumnCheck.council?(c) } }
      seen = Hash.new([].freeze)
      (ordinary + council).flat_map { |report| counted_report(report['columns'], report['identity'], seen) }
    end

    # Hosts count input differently, so rows only combine reports from one host.
    # The contribution orders the rows; neither key reaches the hidden record.
    def counted_report(columns, identity, seen)
      keys = response_keys(identity)
      overlap = keys.flat_map { |key| seen[key] }.uniq
      counted = columns.map { |column| without_overlap(column, overlap) }
      measured = measured_metrics(counted)
      keys.each { |key| seen[key] |= measured }
      counted.map { |column| column.merge(identity.slice('host', 'contribution')) }
    end

    def response_keys(identity)
      identity['responses'].map { |response| [identity['host'], response] }
    end

    def measured_metrics(columns)
      UsageRows::METRICS.filter_map do |metric, _|
        metric if columns.any? { |column| UsageRows::AMOUNT.match?(column[metric]) }
      end
    end

    # Mark repeated amounts in the checked copy too. Older writers sum those saved
    # cells directly. Keep the value recoverable if the overlapping report goes away.
    def without_overlap(column, overlap)
      return column unless UsageColumnCheck.council?(column)

      UsageRows::METRICS.each do |key,|
        value = column[key].delete_suffix(' (excluded)')
        column[key] = overlap.include?(key) && UsageRows::AMOUNT.match?(value) ? "#{value} (excluded)" : value
      end
      return column if overlap.empty?

      column.merge('label' => "#{column['label']} (overlap, repeated values excluded)")
    end

    def parse_hidden(text)
      JSON.parse(text)
    rescue JSON::ParserError
      raise Error, 'A carried usage record has unreadable columns; restore or remove it in the PR body.'
    end

    def columns(value)
      raise Error, 'Publication usage record columns must be a list.' unless value.is_a?(Array)
      raise Error, 'Publication usage record columns must include at least one column.' if value.empty?

      value.map.with_index { |column, index| column_cells(column, index) }
    end

    def column_cells(column, index)
      raise Error, "Publication usage column #{index + 1} must be an object." unless column.is_a?(Hash)

      column_keys(column, index)
      KEYS.to_h { |key| [key, cell(column, key, index)] }
    end

    def column_keys(column, index)
      missing = KEYS - column.keys
      extra = column.keys - KEYS
      return if missing.empty? && extra.empty?

      problem = missing.empty? ? "unknown fields: #{extra.join(', ')}" : "missing fields: #{missing.join(', ')}"
      raise Error, "Publication usage column #{index + 1} has #{problem}."
    end

    def cell(column, key, index)
      value = column[key]
      unless value.is_a?(String) && !value.strip.empty? && !value.match?(/[\r\n]/)
        raise Error, "Publication usage column #{index + 1} #{key} must be single-line nonempty text."
      end

      text = value.strip
      # These two sequences would close the comment that keeps a record's columns.
      raise Error, "Publication usage column #{index + 1} #{key} must not close a comment." if text.match?(/--!?>/)
      # Kept raw in the hidden record, a tag here would fail the carry shape check and drop the report.
      raise Error, "Publication usage column #{index + 1} #{key} must not contain < or >." if text.match?(/[<>]/)

      text
    end
  end

  # Marks the cost outside the disclosure so a usage-only refresh can update it too.
  module UsageEstimate
    MARKER = '<!-- shaka:estimated-cost -->'
    BLOCK = /^#{Regexp.escape(MARKER)}\n\*\*Estimated (?:token costs|cost):\*\* [^\n]*$/
    BOUNDARY = /^#{Regexp.escape(MARKER)}\r?\n/

    def self.markdown(detail) = "#{MARKER}\n**Estimated token costs:** #{detail.fetch('estimate')}"
    def self.refresh(region, detail) = region.sub(BLOCK) { markdown(detail) }
    def self.metrics(region) = region.split(BOUNDARY, 2)[1]
  end

  # Keeps incomplete coverage visible in the total.
  module UsageCoverage
    COUNCIL_GAP = { 'host' => 'council', 'contribution' => 'review', 'complete' => false,
                    'responses' => [], 'commits' => [], 'sources' => [], 'from' => 'UNKNOWN', 'to' => 'UNKNOWN' }.freeze

    private

    # Older writers carry incomplete reports too. This description-only row has no
    # response, price or commit, so it can never establish handoff coverage.
    def council_coverage
      saved = @reports.reject! { |report| report['identity'] == COUNCIL_GAP }
      flag = @spec['council_partial']
      return unless nested_gap? || flag == true || (saved && flag != false)

      column = UsageColumnCheck::KEYS.to_h { |key| [key, 'UNKNOWN'] }
      column['label'] = 'Unmeasured Council work'
      @reports << record_entry(COUNCIL_GAP.merge('columns' => [column]))
    end

    def nested_gap?
      @reports.any? { |report| report['columns'].any? { |column| UsageColumnCheck.nested_gap?(column) } }
    end

    # Review spend alone must not read as the PR's total, so a total without a priced
    # implementation report says so; a sum of nothing stays UNKNOWN, never $0. Shared
    # planning may hold implementation work, but its roles are not read, so it is flagged too.
    def estimate(rows, columns)
      total = rows.summary&.delete_suffix(' estimated')
      return 'UNKNOWN' unless total

      missing = missing_implementation(columns)
      missing ? "#{total.delete_suffix('+')}+ (#{missing})" : total
    end

    def council_report?(report)
      report['columns'].any? { |column| UsageColumnCheck.council?(column) }
    end

    # A degraded incomplete refresh for responses already covered by a complete report of the same
    # host and contribution adds no new work and must not double-count their recorded cost.
    def drop_redundant_incomplete(reports)
      reports.reject { |report| redundant_incomplete?(report, reports) }
    end

    def redundant_incomplete?(report, reports)
      identity = report['identity']
      return false if council_report?(report) || identity['complete'] != false || identity['responses'].empty?

      covered = reports.select { |other| complete_match?(other, identity) }
                       .flat_map { |other| other['identity']['responses'] }
      (identity['responses'] - covered).empty?
    end

    def complete_match?(other, identity)
      prior = other['identity']
      !council_report?(other) && prior['complete'] == true &&
        prior['host'] == identity['host'] && prior['contribution'] == identity['contribution']
    end

    # A report from before the table is listed below it and not counted in the total.
    def implementation_counted?(columns)
      implementation = columns.select { |column| column['contribution'] == 'implementation' }
      earlier = earlier_reports.any? do |block|
        UsageRecords.text_records(block).any? { |record| record['contribution'] == 'implementation' }
      end
      implementation.any? && implementation.all? { |column| UsageRows.priced?(column['usd']) } && !earlier
    end
  end

  # Renders the PR usage table so every host publishes the same rows and alignment.
  class UsageDetails
    # Hand-written notes are what made each host publish a different shape.
    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && UsageDetails.usage_summary?(item['summary']) }

      raise Error, 'Publication usage must be supplied as the usage object, not a details item.'
    end

    include UsageColumnCheck
    include UsageCoverage
    include ImplementationGap

    SUMMARY = 'Usage and cost'
    GUIDE = '[Understand the columns and accounting rules](https://shaka.shakacode.com/docs/reference/usage-and-cost).'
    REQUIRED = %w[note records].freeze
    OPTIONAL = %w[carried council_partial implementation_gap].freeze
    # Each record's columns ride in a comment, so a later publish can put them back in the table.
    HIDDEN = /^<!-- usage-columns (.*) -->$/

    def self.usage_summary?(summary) = summary.to_s.match?(/usage/i)

    def initialize(spec)
      @spec = spec
    end

    def detail(include_records: true)
      checked
      columns = counted_columns
      rows = UsageRows.new(columns, earlier: earlier_reports.any?)
      { 'summary' => SUMMARY, 'body' => body(rows, include_records:), 'estimate' => estimate(rows, columns) }
    end

    private

    def body(rows, include_records: true)
      parts = [rows.table, rows.legend, GUIDE, UsagePricing.details(pricing_pairs)]
      parts << UsagePricing.concise(@note) unless @note.empty?
      parts.concat(earlier_reports)
      parts.concat(record_blocks) if include_records
      parts.compact.join("\n\n")
    end

    def checked
      raise Error, 'Publication usage must be an object.' unless @spec.is_a?(Hash)

      refuse_keys(@spec.keys - (REQUIRED + OPTIONAL), 'has unknown fields')
      refuse_keys(REQUIRED - @spec.keys, 'is missing fields')
      @note = note(@spec['note'])
      @carried = carried_blocks
      @reports = carried_reports + records
      coverage_gaps
    end

    def coverage_gaps
      @reports = drop_redundant_incomplete(@reports)
      @reports = with_implementation_gap(@reports)
      council_coverage
    end

    def refuse_keys(keys, problem)
      raise Error, "Publication usage #{problem}: #{keys.join(', ')}." unless keys.empty?
    end

    def note(value)
      raise Error, 'Publication usage note must be text.' unless value.is_a?(String)

      # The same checks as a record's note keep this one from closing the usage disclosure.
      UsagePricing.checked(value).to_s
    end

    # Carry sets this from the published body; a record's columns join the table,
    # and a report from before the table existed stays below it as it was.
    def carried_blocks
      return [] unless @spec.key?('carried')

      value = @spec['carried']
      raise Error, 'Publication usage carried must be text.' unless value.is_a?(String)

      text = PublicationText.checked(value.strip, 'usage carried')
      text.to_enum(:scan, UsageRecords::BLOCK).map { Regexp.last_match[0] }
    end

    def carried_reports
      @carried.filter_map do |block|
        hidden = block[HIDDEN, 1]
        next unless hidden

        identity = UsageRecords.text_records(block).first
        raise Error, 'Unreadable usage identity. Restore or remove the record in the PR body.' unless identity

        { 'columns' => columns(parse_hidden(hidden)), 'identity' => identity,
          'note' => UsagePricing.from_block(block), 'block' => block }
      end
    end

    def earlier_reports = @carried.grep_v(HIDDEN)

    # One [label, note] pair per shown report, fresh and carried alike.
    def pricing_pairs
      @reports.flat_map { |entry| entry['columns'].map { |column| [column['label'], entry['note']] } }
    end

    # Every row comes from a record, so a later publish can carry what this one showed.
    def records
      value = @spec['records']
      unless value.is_a?(Array) && !value.empty?
        raise Error, 'Publication usage records must be a list with at least one record.'
      end

      # A record copied twice is one report, as carry treats one identity; counting it twice would
      # double its cost.
      value.map { |fields| record_entry(fields) }.uniq { |entry| entry['identity'] }
    end

    def record_entry(fields)
      raise Error, 'Publication usage record must be an object.' unless fields.is_a?(Hash)

      copied = fields.dup
      nested = copied.delete('columns')
      note = UsagePricing.checked(copied.delete('note'))
      { 'identity' => UsageRecordCarry.identity!(copied), 'columns' => columns(nested), 'note' => note }
    end

    # Preserve carried blocks, updating their columns when overlap changes.
    def record_blocks
      blocks = @reports.map do |entry|
        cells = "<!-- usage-columns #{JSON.generate(entry['columns'])} -->"
        next entry['block'].sub(HIDDEN) { cells } if entry['block']

        hidden = [cells, UsagePricing.hidden(entry['note'])]
        "#{UsageRecords.begin_mark(entry['identity'])}\n#{hidden.compact.join("\n")}\n#{UsageRecords::END_MARK}"
      end
      UsagePricing.shared(blocks)
    end
  end
end
