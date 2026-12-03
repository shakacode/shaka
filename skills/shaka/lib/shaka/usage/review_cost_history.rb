# frozen_string_literal: true

require_relative '../local_review/usage'
require_relative 'journal'
require_relative 'review_cost_snapshot'

module Shaka
  # Older review ledgers have execution tables but no native response IDs.
  module ReviewCostTables
    MAIN = /\A<!-- shaka:reply:(local-review-loop-[0-9a-f]{12}-[0-9a-f]{12}) -->\n/
    SECTION = "<details>\n<summary>Findings, assessments, and execution metadata</summary>\n"
    TABLE = "### Execution metadata\n\n| Round | Commit | Reviewer | Findings | Tokens | Cost |\n" \
            "| --- | --- | --- | --- | --- | --- |\n"
    Round = Data.define(:commit, :provider, :tokens, :cost) do
      def subject = [commit, provider]
    end

    module_function

    def read(github)
      journal = UsageJournal.new(github)
      github.issue_comments.each_with_object({}) do |comment, ledgers|
        body = comment['body'].to_s.gsub("\r\n", "\n")
        key = body[MAIN, 1]
        next unless key && journal.writer?(comment)

        rows = ledger(body, github.repository)
        ledgers[key] = rows == ledgers.fetch(key, rows) ? rows : nil
      end
    end

    def ledger(body, repository)
      section = body.partition(SECTION).last.partition("\n</details>").first
      table = section.split(TABLE, -1)
      return unless table.size == 2

      parse_lines(table.last, repository)
    end

    def parse_lines(text, repository)
      lines = text.lines.take_while { |line| line.start_with?('| ') }
      return if lines.empty?
      return unless lines.each_with_index.all? { |line, i| line.start_with?("| #{i + 1} | ") }

      lines.map { |line| round(line, repository) }
    end

    def round(line, repository)
      _, commit, reviewer, _, tokens, price = line.strip.delete_prefix('| ').delete_suffix(' |').split(' | ', 6)
      provider = reviewer.to_s[%r{\A([a-z0-9_-]+)/[a-z0-9_-]+(?:<br>|\z)}, 1]
      Round.new(commit_sha(commit, repository), provider, ReviewCostSnapshot.fingerprint(tokens), amount(price))
    end

    def commit_sha(cell, repository)
      url = "https://github.com/#{repository}/commit/"
      cell.to_s[/\A\[`([a-f0-9]{7})`\]\((?i:#{Regexp.escape(url)})(\1[a-f0-9]{33})\)\z/, 2]
    end

    def amount(price)
      match = /\A(\$[0-9]+\.[0-9]{2})([+])? (?:estimated|est\.)\z/.match(price.to_s)
      match && (match[2] ? "#{match[1]} (partial)" : match[1])
    end
  end

  # Only add rounded estimates for work disjoint from the native records. An
  # ambiguous overlap leaves a visible gap. No synthetic response enters a snapshot.
  class ReviewCostHistory
    attr_reader :marker

    def self.carry(content, pull, recover_from: nil)
      updated, stats = UsageRecords.carry_from(content, pull)
      usage = UsageRecordCarry.structured_usage(updated)
      unless usage && !stats['skipped']
        raise Error, 'Review cost recovery needs structured usage on a same-repository PR.' if recover_from

        return [updated, stats]
      end
      history = from_pull(pull, recover_from, stats)
      return [updated, stats] unless history

      [updated.merge('usage' => usage.merge(review_history: history)), stats]
    end

    def self.from_pull(pull, recover_from, stats)
      ledgers = ReviewCostSnapshot.load(pull)
      if recover_from
        stats['review_cost_recovery'] = ledgers ? 'saved snapshot kept' : 'no eligible ledgers found'
        unless ledgers
          ledgers = ReviewCostTables.read(recover_from)
          stats['review_cost_recovery'] = recovered_counts(ledgers) unless ledgers.empty?
        end
      end
      return if !ledgers || ledgers.empty?

      new(ledgers, ReviewCostSnapshot.marker(pull, ledgers))
    end

    # A reviewed preview can load an older renderer. Give it its native usage shape,
    # then restore the installed publisher's accounting without changing other sections.
    def self.preview(content, root)
      usage = content['usage']
      return yield(content) unless root && usage.is_a?(Hash) && usage[:review_history]

      detail = UsageDetails.new(usage).detail
      plain = usage.except(:review_history)
      rendered = yield(content.merge('usage' => plain))
      updated = UsageDetailsBlock.replace(rendered, UsageDetailsBlock.from_detail(detail))
      raise Error, 'The preview could not locate its usage section.' unless updated

      ThroughputStats.refresh_spend(UsageEstimate.refresh(updated, detail), detail.fetch('estimate'))
    end

    def self.recovered_counts(ledgers)
      unreadable = ledgers.values.count(nil)
      "readable ledgers: #{ledgers.size - unreadable}, unreadable: #{unreadable}"
    end

    def initialize(ledgers, marker)
      @marker = marker
      # Separate ledgers may include copies of the same round but lack a shared ID.
      @unreadable = ledgers.values.count(nil)
      @ledgers = ledgers.compact
    end

    def reconcile(records)
      return [[], nil] if @ledgers.empty? && @unreadable.zero?

      remaining = records.dup
      columns = []
      missing = @ledgers.sum do |key, rounds|
        rounds.count { |round| !accounted?(round, key, records, remaining, columns) }
      end
      columns << { 'label' => 'Unreadable review ledger', 'contribution' => 'review' } if @unreadable.positive?
      subtotal = review_subtotal(records, columns)
      [columns, note(missing, subtotal)]
    end

    private

    def accounted?(round, key, records, remaining, columns)
      index = remaining.index { |entry| matches?(entry, round) }
      return priced?(remaining.delete_at(index)) if index

      price = round.cost if disjoint?(round, key, records)
      columns << { 'label' => 'Published review ledger', 'contribution' => 'review', 'usd' => price }
      price && !price.end_with?(' (partial)')
    end

    def disjoint?(round, key, records)
      return false unless round.commit && round.provider
      return false if records.any? { |entry| overlaps?(entry, round) }

      !repeated?(round, key)
    end

    def repeated?(round, key)
      @ledgers.any? { |other, rounds| other != key && rounds.any? { |r| r.subject == round.subject } }
    end

    def priced?(entry)
      entry.fetch('columns').all? { |col| UsageRows::AMOUNT.match?(col['usd']) && !col['usd'].end_with?(' (partial)') }
    end

    def review_subtotal(records, extra)
      reviews = records.select { |entry| entry['identity']['contribution'] == 'review' }
      columns = reviews.flat_map { |entry| entry['columns'] } + extra
      UsageRows.new(columns).summary unless columns.empty?
    end

    def note(missing, subtotal)
      rounds = @ledgers.values.sum(&:size)
      text = "Review subtotal: #{subtotal || 'UNKNOWN'}. Published review ledgers cover #{rounds} rounds. " \
             "#{missing} have unknown or unresolved prices. Ledger-only estimates use the published rounding."
      @unreadable.zero? ? text : "#{text} Unreadable ledgers: #{@unreadable}. Their rounds and prices are unknown."
    end

    def overlaps?(entry, round)
      return false unless entry['columns'].any? { |col| [round.provider, 'UNKNOWN'].include?(col['provider']) }

      commits = entry['identity']['commits']
      commits.empty? || commits.include?(round.commit) || same_tokens?(entry, round)
    end

    def same_tokens?(entry, round)
      round.tokens && ReviewCostSnapshot.fingerprint(LocalReviewUsage.tokens(entry)) == round.tokens
    end

    def matches?(entry, round)
      return false if !round.cost && priced?(entry)

      entry['identity']['contribution'] == 'review' && entry['identity']['commits'] == [round.commit] &&
        entry['columns'].any? { |col| col['provider'] == round.provider } &&
        same_tokens?(entry, round)
    end
  end
end
