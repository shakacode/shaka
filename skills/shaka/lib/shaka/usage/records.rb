# frozen_string_literal: true

require 'json'
require 'time'
require_relative 'usage_record_carry'
require_relative 'usage_record_shape'

module Shaka
  # Keeps usage reports from earlier hosts, models, and reviews when a description is republished.
  # Each `shaka usage` report is wrapped in hidden markers naming what it counted, so a later agent
  # on any host can tell a refreshed snapshot from a disjoint contribution.
  module UsageRecords
    BEGIN_PREFIX = '<!-- shaka:usage '
    END_MARK = '<!-- shaka:usage:end -->'
    # A block ends before any later begin marker, so a lost end marker cannot swallow the next report.
    OPENING = Regexp.escape(BEGIN_PREFIX)
    BLOCK = /#{OPENING}([^\n]*) -->\n(?:(?!#{OPENING}).)*?#{Regexp.escape(END_MARK)}/m
    FIELDS = %w[host sources responses contribution commits complete from to].freeze

    module_function

    def begin_mark(fields) = "#{BEGIN_PREFIX}#{JSON.generate(fields)} -->"

    # Anyone who can edit a same-repository PR body has write access. A fork author can edit
    # theirs, so a fork's reports are never carried as the helper's own evidence.
    def carry_from(content, pull)
      head = pull.dig('head', 'repo', 'full_name')
      return carry(content, pull['body']) if head && head == pull.dig('base', 'repo', 'full_name')

      [UsageRecordCarry.without_caller_carry(content),
       { 'retained' => 0, 'replaced' => 0, 'dropped' => 0, 'skipped' => 'fork' }]
    end

    # Returns the content with carried records prepended to its usage body, and what happened.
    def carry(content, existing)
      stats = { 'retained' => 0, 'replaced' => 0, 'dropped' => 0 }
      return carry_structured(content, existing, stats) if UsageRecordCarry.structured_usage(content)

      usages = usage_details(content)
      usage = usages.first
      region = Publishing.managed_region(existing)
      kept = usage && region ? carried(region, usages.map { |item| item['body'].to_s }.join("\n\n"), stats) : []
      return [content, stats] if kept.empty?

      [with_usage_body(content, usage, [*kept, usage['body']].join("\n\n")), stats]
    end

    def carry_structured(content, existing, stats)
      usage = content['usage'].except('carried')
      UsageRecordCarry.apply(self, content.merge('usage' => usage), usage, existing, stats)
    end

    def carried(region, body, stats, groups = nil)
      groups ||= { ordinary: text_records(body) }
      stats['dropped'] += unterminated(region)
      blocks = parsed_blocks(region)
      shaped = blocks.filter_map { |text, fields| fields if UsageRecordShape.report_shape?(text) }
      blocks.filter_map do |text, fields|
        outcome = outcome(text, fields, groups, body, shaped)
        stats[outcome] += 1 if outcome
        text if outcome == 'retained'
      end
    end

    def parsed_blocks(region)
      region.to_enum(:scan, BLOCK).map { [Regexp.last_match[0], parse(Regexp.last_match[1])] }
    end

    # A report already pasted into the new body is neither carried nor counted.
    def outcome(text, fields, groups, body, others = [])
      return 'dropped' unless fields && UsageRecordShape.report_shape?(text)
      return if body.include?(text)

      candidates = UsageRecordCarry.replacements(groups, text)
      candidates.any? { |fresh| replaced?(fields, fresh, others) } ? 'replaced' : 'retained'
    end

    # An identical identity is the same report published again, whatever its completeness.
    def replaced?(fields, fresh, others)
      fresh.include?(fields) || superseded?(fields, fresh) ||
        UsageRecordCarry.read_nothing_covered?(fields, fresh + others)
    end

    def unterminated(region) = region.scan(BEGIN_PREFIX).size - region.scan(BLOCK).size

    # A new report must pass the same shape check before it may replace history.
    def text_records(text)
      text.to_enum(:scan, BLOCK).filter_map do
        parse(Regexp.last_match[1]) if UsageRecordShape.report_shape?(Regexp.last_match[0])
      end
    end

    def parse(json)
      UsageRecordCarry.identity(JSON.parse(json))
    rescue JSON::ParserError
      nil
    end

    # New reports replace an old one only when they hold every response it counted, so neither a
    # partial overlap nor an empty snapshot of an unreadable source deletes measured usage. An old
    # report without response IDs is replaced by a new one from the same source over an
    # overlapping or unknown interval, since nothing shows them to be different work.
    # A replacement must also keep the old report's contribution, or mark it shared, and every commit it named.
    def superseded?(old, fresh)
      same_host = fresh.select do |new|
        new['host'] == old['host'] && replaces?(old, new) && same_attribution?(old, new)
      end
      covered?(old, same_host) || same_host.any? { |new| new['complete'] == true && fallback_match?(old, new) }
    end

    # A partial report may replace only another partial one; a complete report keeps what it measured.
    def replaces?(old, new) = new['complete'] == true || (new['complete'] == false && old['complete'] == false)

    def same_attribution?(old, new)
      (old['contribution'] == new['contribution'] || new['contribution'] == 'shared-planning') &&
        (Array(old['commits']) - Array(new['commits'])).empty?
    end

    def covered?(old, same_host)
      old['responses'].any? && (old['responses'] - same_host.flat_map { |new| new['responses'] }).empty?
    end

    def fallback_match?(old, new)
      return false unless old['responses'].empty?

      old['sources'].intersect?(new['sources']) && intervals_touch?(old, new)
    end

    def intervals_touch?(old, new)
      from, to, new_from, new_to = [old['from'], old['to'], new['from'], new['to']].map { |stamp| time(stamp) }
      return true unless from && to && new_from && new_to

      from <= new_to && new_from <= to
    end

    def time(stamp)
      Time.iso8601(stamp)
    rescue ArgumentError, TypeError
      nil
    end

    # Carried reports join the first usage section; every usage section holds new reports.
    def usage_details(content)
      details = content.is_a?(Hash) ? content['details'] : nil
      return [] unless details.is_a?(Array)

      details.select { |item| item.is_a?(Hash) && item['summary'].to_s.match?(/usage/i) }
    end

    def with_usage_body(content, usage, body)
      details = content['details'].map { |item| item.equal?(usage) ? usage.merge('body' => body) : item }
      content.merge('details' => details)
    end
  end
end
