# frozen_string_literal: true

require 'json'

module Shaka
  # Antigravity CLI `agy --output-format json` writes one result object instead of a JSONL transcript.
  module AntigravityPrintResult
    PRINT_COUNTERS = { 'input_tokens' => 'input_tokens', 'cached_input_tokens' => 'cache_read_tokens',
                       'output_tokens' => 'output_tokens', 'reasoning_output_tokens' => 'thinking_tokens',
                       'total_tokens' => 'total_tokens' }.freeze

    private

    def print_result(file)
      return unless File.file?(file)

      record = parse_print_json(file)
      return unless print_record?(record)

      print_object(record)
    end

    def parse_print_json(file)
      text = File.read(file, encoding: 'UTF-8')
      JSON.parse(text) if text.valid_encoding? && text.lstrip.start_with?('{')
    rescue JSON::ParserError, SystemCallError, EncodingError
      nil
    end

    def print_record?(record)
      record.is_a?(Hash) && !AntigravityTranscript.step?(record) &&
        (record.key?('conversation_id') || record.key?('shaka_usage_scope'))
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
