# frozen_string_literal: true

require 'json'

module Shaka
  # Antigravity CLI `agy --output-format json` writes one result object instead of a JSONL transcript.
  module AntigravityPrintResult
    PRINT_COUNTERS = { 'input_tokens' => 'input_tokens', 'cached_input_tokens' => 'cache_read_tokens',
                       'output_tokens' => 'output_tokens', 'reasoning_output_tokens' => 'thinking_tokens' }.freeze

    private

    def print_result(file)
      return unless File.file?(file)

      record = parse_print_json(file)
      return unless print_record?(record)

      print_object(record)
    end

    # Inspect only the first line before reading the whole file so long JSONL transcripts stay streaming.
    def parse_print_json(file)
      File.open(file, encoding: 'UTF-8') { |io| read_print_json(io) }
    rescue JSON::ParserError, SystemCallError, EncodingError
      nil
    end

    def read_print_json(io)
      first = io.gets
      return unless json_object_line?(first)
      return JSON.parse(first + io.read.to_s) if first.strip == '{'

      record = JSON.parse(first)
      record if print_record?(record) && io.read.to_s.strip.empty?
    end

    def json_object_line?(line) = line&.valid_encoding? && line.lstrip.start_with?('{')

    # Only Shaka's fresh single-turn CLI launch establishes that this aggregate covers one independent call.
    def print_record?(record)
      record.is_a?(Hash) && !AntigravityTranscript.step?(record) &&
        record['shaka_usage_scope'] == 'independent_call'
    end

    def print_object(record)
      identity = record['conversation_id']
      return [unreadable, nil] if print_error?(record) || !valid_conversation?(identity)

      [print_snapshot(identity, record), identity]
    end

    def print_error?(record)
      record['status'] != 'SUCCESS' || (record['error'].is_a?(String) && !record['error'].strip.empty?)
    end

    def valid_conversation?(identity)
      identity.is_a?(String) && identity.match?(AntigravityTranscript::IDENTITY)
    end

    def print_snapshot(identity, record)
      model = AntigravityTranscript.model(record)
      effort = AntigravityTranscript.effort(model) || print_effort(record['effort'])
      { identity => { 'response_id' => identity, 'turn_id' => identity, 'timestamp' => record['timestamp'],
                      'aggregate' => true,
                      'configuration' => [AntigravityTranscript.provider(model), model, nil, effort],
                      'usage' => print_tokens(record['usage']) } }
    end

    def print_effort(value)
      value if value.is_a?(String) && AntigravityTranscript::EFFORTS.include?(value)
    end

    def print_tokens(usage)
      return {} unless usage.is_a?(Hash)

      PRINT_COUNTERS.transform_values { |key| AntigravityTranscript.counter(usage[key]) }
    end
  end
end
