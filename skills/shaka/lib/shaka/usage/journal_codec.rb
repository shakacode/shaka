# frozen_string_literal: true

require 'json'
require 'zlib'
require_relative '../error'
require_relative '../publication/usage_details'
require_relative '../publication/usage_pricing'
require_relative 'journal_records'
require_relative 'usage_record_carry'

module Shaka
  # Frames and safely decompresses the compact v2 usage-journal comment payload.
  module UsageJournalPayload
    PREFIX = '<!-- shaka:usage-journal-data:v2 '
    LINE = %r{^<!-- shaka:usage-journal-data:v2 ([A-Za-z0-9+/=]+) -->$}
    BASE64 = %r{\A(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?\z}
    MAX_INFLATED = 4 * 1024 * 1024

    module_function

    def pack(data)
      encoded = [Zlib::Deflate.deflate(JSON.generate(data))].pack('m0')
      "#{PREFIX}#{encoded} -->"
    end

    def unpack(body)
      JSON.parse(inflate(extract(body)))
    rescue JSON::ParserError
      raise Error, 'Usage journal contains malformed columns.'
    end

    def extract(body)
      matches = body.scan(LINE)
      encoded = matches.first&.first
      unless body.scan(PREFIX).size == 1 && matches.size == 1 && encoded && !encoded.empty? && encoded.match?(BASE64)
        raise Error, 'Usage journal contains malformed records.'
      end

      encoded.unpack1('m0')
    end

    def inflate(compressed)
      inflater = Zlib::Inflate.new
      output = read_stream(inflater, compressed)
      verify_inflated(inflater, compressed, output)
      output
    rescue Zlib::Error
      raise Error, 'Usage journal contains malformed records.'
    ensure
      inflater&.close unless inflater&.closed?
    end

    def read_stream(inflater, compressed)
      output = +''
      inflater.inflate(compressed) { |chunk| append_bounded(output, chunk) }
      append_bounded(output, inflater.finish)
      output
    end

    def append_bounded(output, chunk)
      raise Error, 'Usage journal payload exceeds size limit.' if output.bytesize + chunk.bytesize > MAX_INFLATED

      output << chunk
    end

    def verify_inflated(inflater, compressed, output)
      output.force_encoding(Encoding::UTF_8)
      return if inflater.finished? && inflater.total_in == compressed.bytesize && output.valid_encoding?

      raise Error, 'Usage journal contains malformed records.'
    end
  end

  # Packs per-response journal records into factored v2 groups and restores canonical records on read.
  module UsageJournalCodec
    ROUTE = %w[label provider model routed effort].freeze
    METRICS = %w[credits usd input cached_input output reasoning_output cache_writes].freeze
    GROUP_KEYS = %w[host sources contribution commits complete covers_task note route rows].freeze
    REQUIRED_GROUP_KEYS = (GROUP_KEYS - %w[covers_task]).freeze
    TOP_KEYS = %w[groups notes v].freeze

    module_function

    def encode(records)
      raise Error, 'Usage journal requires nonempty records.' unless records.is_a?(Array) && !records.empty?

      notes = []
      groups = records.map { |record| normalized(record) }
                      .group_by { |entry| group_key(entry, notes) }
                      .map { |key, entries| encode_group(key, entries) }
      UsageJournalPayload.pack('v' => 2, 'notes' => notes, 'groups' => groups)
    end

    def decode(body)
      payload = UsageJournalPayload.unpack(body)
      notes, groups = checked_payload(payload)
      records = groups.flat_map { |group| decode_group(group, notes) }
      raise Error, 'Usage journal contains malformed records.' if records.empty?

      records
    end

    def normalized(record)
      UsageJournalRecords.validate(record)
      identity = UsageRecordCarry.identity!(record.slice(*UsageRecords::FIELDS))
      column = UsageColumnCheck::KEYS.to_h { |key| [key, record['columns'][0][key].strip] }
      note = UsagePricing.checked(record['note'])
      identity.merge('columns' => [column], 'note' => note, 'covers_task' => record['covers_task'] == true)
    end

    def group_key(entry, notes)
      note = note_index(entry['note'], notes)
      [*entry.values_at('host', 'sources', 'contribution', 'commits', 'complete', 'covers_task'),
       note, entry['columns'][0].values_at(*ROUTE)]
    end

    def note_index(note, notes)
      return nil unless note

      notes.index(note) || ((notes << note).size - 1)
    end

    def encode_group(key, entries)
      host, sources, contribution, commits, complete, covers_task, note, route = key
      group = { 'host' => host, 'sources' => sources, 'contribution' => contribution,
                'commits' => commits, 'complete' => complete, 'note' => note, 'route' => route,
                'rows' => entries.map { |entry| encode_row(entry) } }
      covers_task ? group.merge('covers_task' => true) : group
    end

    def encode_row(entry)
      to = entry['to'] == entry['from'] ? nil : entry['to']
      [entry['responses'].first, entry['from'], to, *entry['columns'][0].values_at(*METRICS)]
    end

    def checked_payload(payload)
      unless payload.is_a?(Hash) && payload.keys.sort == TOP_KEYS && payload['v'] == 2 &&
             valid_notes?(payload['notes']) && payload['groups'].is_a?(Array) && !payload['groups'].empty?
        raise Error, 'Usage journal contains malformed records.'
      end

      [payload['notes'], payload['groups']]
    end

    def valid_notes?(notes)
      notes.is_a?(Array) && notes.all? { |note| note.is_a?(String) && UsagePricing.checked(note) == note }
    rescue Error
      false
    end

    def decode_group(group, notes)
      check_group!(group, notes)
      note = group['note'] ? notes.fetch(group['note']) : nil
      group['rows'].map { |row| decode_row(group, note, row) }
    end

    def check_group!(group, notes)
      unless group.is_a?(Hash) && (group.keys - GROUP_KEYS).empty? && (REQUIRED_GROUP_KEYS - group.keys).empty? &&
             valid_group_fields?(group, notes)
        raise Error, 'Usage journal contains an invalid record.'
      end
    end

    def valid_group_fields?(group, notes)
      valid_note_ref?(group['note'], notes) && valid_covers_task?(group) &&
        group['route'].is_a?(Array) && group['route'].size == ROUTE.size &&
        group['rows'].is_a?(Array) && !group['rows'].empty?
    end

    def valid_note_ref?(index, notes)
      index.nil? || (index.is_a?(Integer) && index >= 0 && index < notes.size)
    end

    def valid_covers_task?(group)
      !group.key?('covers_task') || group['covers_task'] == true
    end

    def decode_row(group, note, row)
      raise Error, 'Usage journal contains an invalid record.' unless row.is_a?(Array) && row.size == 3 + METRICS.size

      record = build_record(group, note, row)
      UsageJournalRecords.validate(record)
      record
    end

    def build_record(group, note, row)
      response_id, from, to, *metrics = row
      column = ROUTE.zip(group['route']).to_h.merge(METRICS.zip(metrics).to_h)
      record = group.slice('host', 'sources', 'contribution', 'commits', 'complete').merge(
        'responses' => response_id.nil? ? [] : [response_id], 'from' => from, 'to' => to.nil? ? from : to,
        'columns' => [column], 'note' => note
      )
      group['covers_task'] == true ? record.merge('covers_task' => true) : record
    end
  end
end
