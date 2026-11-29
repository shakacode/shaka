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
    class OversizedError < Error; end

    PREFIX = '<!-- shaka:usage-journal-data:v2 '
    LINE = %r{^<!-- shaka:usage-journal-data:v2 ([A-Za-z0-9+/=]+) -->$}
    BASE64 = %r{\A(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?\z}
    MAX_INFLATED = 4 * 1024 * 1024

    module_function

    def pack(data)
      json = JSON.generate(data)
      raise OversizedError, 'Usage record exceeds the comment limit; narrow the selected source.' if
        json.bytesize > MAX_INFLATED

      encoded = [Zlib::Deflate.deflate(json)].pack('m0')
      "#{PREFIX}#{encoded} -->"
    end

    def unpack(body)
      JSON.parse(inflate(extract(body)))
    rescue JSON::ParserError
      raise Error, 'Usage journal contains malformed columns.'
    end

    def extract(body)
      encoded = single_payload(body)
      raise Error, 'Usage journal contains malformed records.' unless encoded&.match?(BASE64)

      encoded.unpack1('m0')
    rescue ArgumentError
      raise Error, 'Usage journal contains malformed records.'
    end

    def single_payload(body)
      matches = body.scan(LINE)
      return unless body.scan(PREFIX).size == 1 && matches.size == 1

      encoded = matches[0][0]
      encoded unless encoded.empty?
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

  # Packs canonical per-response records into a compressed v2 payload and validates them on read.
  module UsageJournalCodec
    TOP_KEYS = %w[records v].freeze
    RECORD_KEYS = (UsageRecords::FIELDS + %w[columns covers_task note]).sort.freeze
    OPTIONAL_KEYS = %w[covers_task].freeze

    module_function

    def encode(records)
      raise Error, 'Usage journal requires nonempty records.' unless records.is_a?(Array) && !records.empty?

      UsageJournalPayload.pack('v' => 2, 'records' => records.map { |record| canonical(record) })
    end

    def decode(body)
      payload = UsageJournalPayload.unpack(body)
      records = checked_records(payload)
      records.map { |record| decode_record(record) }
    end

    def canonical(record)
      UsageJournalRecords.validate(record)
      identity = UsageRecordCarry.identity!(record.slice(*UsageRecords::FIELDS))
      column = UsageColumnCheck::KEYS.to_h { |key| [key, record['columns'][0][key].strip] }
      note = UsagePricing.checked(record['note'])
      entry = identity.merge('columns' => [column], 'note' => note)
      record['covers_task'] == true ? entry.merge('covers_task' => true) : entry
    end

    def checked_records(payload)
      unless payload.is_a?(Hash) && payload.keys.sort == TOP_KEYS && payload['v'] == 2 &&
             payload['records'].is_a?(Array) && !payload['records'].empty?
        raise Error, 'Usage journal contains malformed records.'
      end

      payload['records']
    end

    def decode_record(record)
      unless record.is_a?(Hash) && (record.keys - RECORD_KEYS).empty? &&
             ((RECORD_KEYS - OPTIONAL_KEYS) - record.keys).empty? && valid_covers_task?(record)
        raise Error, 'Usage journal contains an invalid record.'
      end

      UsageJournalRecords.validate(record)
      canonical(record)
    end

    def valid_covers_task?(record)
      !record.key?('covers_task') || record['covers_task'] == true
    end
  end
end
