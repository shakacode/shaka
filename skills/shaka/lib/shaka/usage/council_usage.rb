# frozen_string_literal: true

require_relative 't3_session'
require_relative 'journal'

module Shaka
  # Only the response journal and a cost summary leave the machine. Review evidence is separate.
  class CouncilUsage
    INVALID = 'Expected a private JSON list of Council delegates with host, round and reviewed commit.'

    def initialize(path, environment: ENV)
      rows = JSON.parse(File.read(path))
      raise Error, INVALID unless rows.is_a?(Array) && rows.any? && rows.all? { |row| valid?(row) }

      @delegates = rows.uniq { |row| row.values_at('host', 'thread', 'run', 'round', 'commit') }
      @sessions = T3Session.new(environment)
    rescue SystemCallError, JSON::ParserError, ArgumentError
      raise Error, INVALID
    end

    def publish(journal)
      stored = journal.response_records
      selected = selections(council_rows(stored))
      records = charges(selected, stored)
      comments = records.empty? ? [] : journal.publish(records, event: 'review')
      stored = journal.response_records unless records.empty?
      usage = UsageJournalSnapshots.summary(stored, council_checked: true)
      report(selected, council_rows(stored), usage).merge('comments' => comments)
    end

    private

    # Token-only evidence must not replace a price held only in the description.
    # The journal keeps existing prices when later evidence adds a coverage gap.
    def charges(selected, stored)
      priced = stored.select { |row| measured?(row) }.to_h { |row| [key(row), row] }
      selected.values.flatten.compact.select { |row| measured?(row) || priced.key?(key(row)) }
    end

    def measured?(row) = UsageRows.priced?(row.dig('columns', 0, 'usd'))

    # A saved attribution rules out other rounds. Remaining competing claims are
    # gaps, even when two delegates claim the same saved charge in one round.
    def selections(stored)
      claims = @delegates.to_h do |delegate|
        rows = responses(delegate).map { |row| eligible(row, delegate, stored[key(row)]) }
        [delegate, rows]
      end
      undisputed(claims)
    end

    def undisputed(claims)
      counts = claims.values.flatten.compact.map { |row| key(row) }.tally
      claims.transform_values do |rows|
        rows.map { |row| row if row && counts[key(row)] == 1 }
      end
    end

    def eligible(row, delegate, old)
      return if row['responses'].empty?
      return if old && !attributed?(old, delegate)

      row
    end

    def key(row) = row.values_at('host', 'responses')

    def valid?(row)
      row.is_a?(Hash) && %w[codex claude-code antigravity grok].include?(row['host']) &&
        row['round'].is_a?(Integer) && row['round'].positive? &&
        row['commit'].is_a?(String) && row['commit'].match?(UsageOptions::FULL_SHA)
    end

    def council_rows(stored)
      stored.select { |row| UsageColumnCheck.council?(row['columns'].first) }
            .to_h { |row| [key(row), row] }
    end

    # Ordinary snapshots can share a response and add other commits. Keep the reviewed SHA distinct.
    def attribution(delegate) = "Council R#{delegate['round']} #{delegate['commit'].downcase} "

    def attributed?(row, delegate) = row.dig('columns', 0, 'label').start_with?(attribution(delegate))

    def sidecars?(delegate, file)
      delegate['host'] == 'claude-code' && Dir.glob('subagents/*.jsonl', base: file.delete_suffix('.jsonl')).any?
    end

    def responses(delegate, file = @sessions.file(delegate))
      return [] unless file

      usage = Usage.new(host: delegate['host'], files: [file], turns: [], all_turns: true, council: true,
                        commit: delegate['commit'], contribution: 'review', nested: sidecars?(delegate, file))
      return [] unless usage.single_turn?

      label = attribution(delegate)
      label += UsageColumnCheck::NESTED_GAP if usage.nested_gap?
      usage.response_records.each do |record|
        column = record['columns'].first
        column['label'] = label + column['label']
      end
    end

    # The journal keeps the first price, including on retries after a rate change.
    # Include earlier rounds even when the native files are no longer available.
    def report(selected, stored, usage)
      missing = missing_providers(selected, stored)
      # A complete list for this call cannot prove it includes earlier missing delegates.
      usage['council_partial'] = true if missing.any?
      { 'summary' => describe(subtotal(stored.values), missing), 'usage' => usage }
    end

    def subtotal(council)
      return if council.empty?

      columns = UsageJournalSummary.compact(council).flat_map { |row| row['columns'] }
      UsageRows.new(columns).summary
    end

    def missing_providers(selected, stored)
      selected.filter_map do |delegate, rows|
        saved = rows.map { |row| row && stored[key(row)] }
        next if priced?(saved, delegate)

        "#{delegate['host']} R#{delegate['round']}"
      end.uniq
    end

    def priced?(rows, delegate)
      rows.any? && rows.all? do |row|
        column = row&.dig('columns', 0)
        column && attributed?(row, delegate) &&
          !UsageColumnCheck.nested_gap?(column) && UsageRows.priced?(column['usd'])
      end
    end

    def describe(amount, missing)
      return "#{amount} (complete for listed delegates)" if amount && missing.empty?

      estimate = amount ? "#{amount} (partial)" : 'UNKNOWN'
      "#{estimate} — missing #{missing.join(', ')}"
    end
  end
end
