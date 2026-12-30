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

      @delegates = rows.uniq
      @sessions = T3Session.new(environment)
    rescue SystemCallError, JSON::ParserError, ArgumentError
      raise Error, INVALID
    end

    def publish(journal)
      stored = journal.response_records
      selected = selections(council_rows(stored))
      records = charges(selected)
      comments = records.empty? ? [] : journal.publish(records, event: 'review')
      stored = journal.response_records unless records.empty?
      report(selected, council_rows(stored), journal.collect(stored)).merge('comments' => comments)
    end

    private

    # A missing counter carries no response identity. Keep the gap in coverage only.
    def charges(selected) = selected.values.flatten.reject { |row| row['responses'].empty? }

    def valid?(row)
      row.is_a?(Hash) && %w[codex claude-code antigravity grok].include?(row['host']) &&
        row['round'].is_a?(Integer) && row['round'].positive? &&
        row['commit'].is_a?(String) && row['commit'].match?(UsageOptions::FULL_SHA)
    end

    def council_rows(stored)
      stored.select { |row| UsageColumnCheck.council?(row['columns'].first) }
            .to_h { |row| [row.values_at('host', 'responses'), row] }
    end

    def selections(stored)
      files = @delegates.to_h { |delegate| [delegate, @sessions.file(delegate)] }
      counts = files.values.tally
      files.to_h do |delegate, file|
        rows = file ? responses(delegate, file) : []
        [delegate, compatible(rows, stored, delegate, counts[file] > 1)]
      end
    end

    # Ordinary snapshots can share a response and add other commits. Keep the reviewed SHA distinct.
    def attribution(delegate) = "Council R#{delegate['round']} #{delegate['commit'].downcase} "

    def compatible(rows, index, delegate, ambiguous)
      rows.each do |row|
        next if row['responses'].empty?

        old = index[row.values_at('host', 'responses')]
        return [] if ambiguous && !old
        return [] if old && !old.dig('columns', 0, 'label').start_with?(attribution(delegate))
      end
      rows
    end

    def sidecars?(delegate, file)
      delegate['host'] == 'claude-code' && Dir.glob('subagents/*.jsonl', base: file.delete_suffix('.jsonl')).any?
    end

    def responses(delegate, file)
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
      usage['council_partial'] = missing.any?
      { 'summary' => describe(subtotal(stored.values), missing), 'usage' => usage }
    end

    def subtotal(council)
      return if council.empty?

      columns = UsageJournalSummary.compact(council).flat_map { |row| row['columns'] }
      UsageRows.new(columns).summary
    end

    def missing_providers(selected, stored)
      selected.filter_map do |delegate, rows|
        saved = rows.map { |row| stored[row.values_at('host', 'responses')] }
        next if priced?(saved, delegate)

        "#{delegate['host']} R#{delegate['round']}"
      end
    end

    def priced?(rows, delegate)
      rows.any? && rows.all? do |row|
        column = row&.dig('columns', 0)
        column && column['label'].start_with?(attribution(delegate)) &&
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
