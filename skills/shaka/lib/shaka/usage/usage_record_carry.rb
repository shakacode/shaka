# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/managed_region'
require_relative '../publication/usage_pricing'
require_relative 'usage_record_shape'

module Shaka
  # Carries earlier usage reports when the new description supplies structured records.
  module UsageRecordCarry
    module_function

    def structured_usage(content)
      usage = content.is_a?(Hash) ? content['usage'] : nil
      usage if usage.is_a?(Hash)
    end

    COUNCIL_GAP = '<!-- shaka:council-partial -->'
    PARTIAL = 'council_partial'

    # Only carry may fill `carried`, and only from a same-repository PR body it checked.
    def without_caller_carry(content)
      usage = structured_usage(content)
      usage ? content.merge('usage' => usage.except('carried')) : content
    end

    # A kept report may point to a note that only a replaced report held, so notes are written back in full.
    def apply(records, content, usage, existing, stats)
      fresh = identities(usage)
      region = Publishing.managed_region(existing)
      return [content, stats] unless region

      # A plain journal refresh has no delegate list. Only an explicit coverage result clears the gap.
      usage = usage.merge(PARTIAL => true) if region.include?(COUNCIL_GAP) && usage[PARTIAL] != false
      usage = with_inherited_commits(usage, fresh, records.text_records(region))
      kept = records.carried(region, '', stats, replacement_groups(usage))
      usage = usage.merge('carried' => UsagePricing.inline(kept, blocks(region)).join("\n\n")) unless kept.empty?
      [content.merge('usage' => usage), stats]
    end

    def identities(usage) = Array(usage['records']).map { |fields| identity!(without_columns(fields)) }

    # Ordinary refreshes can replace their own reports. When either side includes
    # Council work, token-only rows cannot establish coverage of a saved price.
    def replacement_groups(usage)
      rows = identities(usage).zip(Array(usage['records']))
      ordinary = rows.filter_map { |identity, row| identity unless council_row?(row) }
      priced = rows.filter_map { |identity, row| identity if priced_row?(row) }
      ordinary == priced ? { ordinary: } : { ordinary:, priced: }
    end

    def replacements(groups, text)
      return groups.values unless groups[:priced]

      hidden = text[UsageDetails::HIDDEN, 1]
      return [groups[:priced]] if hidden && council_row?('columns' => JSON.parse(hidden))

      groups.values
    rescue JSON::ParserError
      groups.values
    end

    def priced_row?(row)
      row['columns'].is_a?(Array) && row['columns'].all? { |c| c.is_a?(Hash) && UsageRows.priced?(c['usd']) }
    end

    def council_row?(row)
      column = row['columns'].first if row['columns'].is_a?(Array)
      column.is_a?(Hash) && column['label'].is_a?(String) && UsageColumnCheck.council?(column)
    end

    # Only a block that passed the identity and shape checks may lend its note, so a dropped one is never read.
    def blocks(region)
      region.to_enum(:scan, UsageRecords::BLOCK).map { Regexp.last_match[0] }.select do |text|
        UsageRecordShape.report_shape?(text) && UsageRecords.text_records(text).any?
      end
    end

    # Each report from a rebased head names only that head. When reports that may replace an earlier
    # one hold every response it counted, those sharing its responses take on its commits, so the
    # usual rule replaces it and the surviving report still names all the work it counts.
    def with_inherited_commits(usage, fresh, earlier)
      return usage if fresh.empty?

      covered = earlier.select { |old| UsageRecords.covered?(old, fresh.select { |new| successor?(old, new) }) }
      records = usage['records'].zip(fresh).map { |record, new| inherit(record, new, covered) }
      usage.merge('records' => records)
    end

    def inherit(record, new, covered)
      commits = (new['commits'] + covered.select { |old| successor?(old, new) && shares?(old, new) }
                                         .flat_map { |old| old['commits'] }).uniq
      commits == new['commits'] ? record : record.merge('commits' => commits)
    end

    def successor?(old, new) = same_work?(old, new) && UsageRecords.replaces?(old, new)

    # A journal response worked on in several roles is shared, and still the work its earlier report counted.
    def same_work?(old, new)
      old['host'] == new['host'] && (old['contribution'] == new['contribution'] ||
        new['contribution'] == 'shared-planning')
    end

    def shares?(old, new) = same_work?(old, new) && old['responses'].intersect?(new['responses'])

    # A report that read no source records nothing about its commits. Once a complete report from
    # the same host measured the same contribution and commits, the empty one only adds noise.
    def read_nothing_covered?(old, reports)
      return false unless old['sources'].empty? && old['responses'].empty?

      reports.any? do |new|
        new['host'] == old['host'] && new['complete'] == true && new['responses'].any? &&
          UsageRecords.same_attribution?(old, new)
      end
    end

    TOKEN = /\A[A-Za-z0-9][A-Za-z0-9._:-]{0,79}\z/
    STAMP = /\A(?:UNKNOWN|\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z)\z/
    CONTRIBUTIONS = %w[implementation review integration shared-planning].freeze

    # Only the checked fields are kept, since the identity is written into an HTML comment.
    def identity(fields)
      fields.slice(*UsageRecords::FIELDS) if shape?(fields) && route?(fields) && lists?(fields)
    end

    def shape?(fields)
      fields.is_a?(Hash) && UsageRecords::FIELDS.all? { |key| fields.key?(key) }
    end

    def route?(fields)
      token?(fields['host']) && CONTRIBUTIONS.include?(fields['contribution']) &&
        [true, false].include?(fields['complete']) && stamp?(fields['from']) && stamp?(fields['to'])
    end

    def lists?(fields)
      array_of(fields['commits']) { |commit| commit.match?(/\A[0-9a-f]{40}\z/) } &&
        %w[sources responses].all? { |key| array_of(fields[key]) { |item| token?(item) } }
    end

    def token?(value) = value.is_a?(String) && value.match?(TOKEN)
    def stamp?(value) = value.is_a?(String) && value.match?(STAMP)

    def array_of(value)
      value.is_a?(Array) && value.all? { |item| item.is_a?(String) && yield(item) }
    end

    def identity!(fields)
      identity(fields) || raise(Error, 'Publication usage record is missing identity fields.')
    end

    def without_columns(fields)
      fields.is_a?(Hash) ? fields.except('columns') : fields
    end
  end
end
