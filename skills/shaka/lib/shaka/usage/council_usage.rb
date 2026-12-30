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
      @nested = []
      @sessions = T3Session.new(environment)
    rescue SystemCallError, JSON::ParserError, ArgumentError
      raise Error, INVALID
    end

    def publish(journal)
      stored = journal.response_records
      selected = selections(stored)
      records = selected.values.flatten
      comments = records.empty? ? [] : journal.publish(records, event: 'review')
      stored = journal.response_records if comments.any?
      { 'comments' => comments, 'summary' => summary(selected, stored) }
    end

    private

    def valid?(row)
      row.is_a?(Hash) && %w[codex claude-code antigravity grok].include?(row['host']) &&
        row['round'].is_a?(Integer) && row['round'].positive? &&
        row['commit'].is_a?(String) && row['commit'].match?(UsageOptions::FULL_SHA)
    end

    def council_rows(stored)
      stored.select { |row| UsageJournalColumns.council?(row['columns'].first) }
    end

    def selections(stored)
      files = @delegates.to_h { |delegate| [delegate, @sessions.file(delegate)] }
      counts = files.values.tally
      index = council_rows(stored).to_h { |row| [row.values_at('host', 'responses'), row] }
      files.to_h do |delegate, file|
        rows = file && counts[file] == 1 ? responses(delegate, file) : []
        [delegate, compatible(rows, index, delegate)]
      end
    end

    # Journal snapshots are immutable. A retry cannot move one to a different round or revision.
    def compatible(rows, index, delegate)
      rows.each do |row|
        old = index[row.values_at('host', 'responses')]
        next unless old
        return [] unless old['commits'] == row['commits']
        return [] unless old.dig('columns', 0, 'label').start_with?("Council R#{delegate['round']} ")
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

      @nested << delegate if usage.nested_gap?
      usage.response_records.each do |record|
        column = record['columns'].first
        column['label'] = "Council R#{delegate['round']} #{column['label']}"
      end
    end

    # The journal keeps the first price, including on retries after a rate change.
    # Include earlier rounds even when the native files are no longer available.
    def summary(selected, stored)
      council = council_rows(stored)
      describe(subtotal(council), missing_providers(selected))
    end

    def subtotal(council)
      return if council.empty?

      columns = UsageJournalSummary.compact(council).flat_map { |row| row['columns'] }
      UsageRows.new(columns).summary
    end

    def missing_providers(selected)
      selected.filter_map do |delegate, rows|
        next if !@nested.include?(delegate) && priced?(rows)

        "#{delegate['host']} R#{delegate['round']}"
      end
    end

    def priced?(rows)
      rows.any? && rows.all? { |row| UsageRows.priced?(row['columns'].first['usd']) }
    end

    def describe(amount, missing)
      return "#{amount} (complete)" if amount && missing.empty?

      estimate = amount ? "#{amount} (partial)" : 'UNKNOWN'
      "#{estimate} — missing #{missing.join(', ')}"
    end
  end
end
