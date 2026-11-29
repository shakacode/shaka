# frozen_string_literal: true

require 'json'
require_relative 'client'

module Shaka
  module AntigravityTowers
    # Reads assistant-authored visible messages from an Antigravity conversation's local transcript.
    # Filters to PLANNER_RESPONSE (MODEL) content so user input and tool outputs cannot spoof setup records.
    class Transcript
      LOGS_SUBPATH = '.system_generated/logs'
      COMPACT = 'transcript.jsonl'
      FULL = 'transcript_full.jsonl'

      def initialize(app_data_dir:)
        @app_data_dir = app_data_dir
      end

      def self.from_env(environment)
        configured = environment['ANTIGRAVITY_APP_DATA_DIR'].to_s.strip
        dir = configured.empty? ? File.join(environment['HOME'] || Dir.home, '.gemini/antigravity') : configured
        new(app_data_dir: dir)
      end

      def read(conversation_id)
        raise Client::Failure, 'invalid_conversation_id' unless Client.valid_id?(conversation_id)

        compact_path = safe_log_path(conversation_id, COMPACT)
        return missing_result(conversation_id) unless compact_path && File.file?(compact_path)

        full_path = safe_log_path(conversation_id, FULL)
        extract(conversation_id, compact_path, full_path)
      rescue SystemCallError, IOError
        { 'status' => 'error', 'reason' => 'transcript_unreadable' }
      end

      private

      def missing_result(conversation_id)
        { 'status' => 'ok', 'id' => conversation_id, 'exists' => false,
          'complete' => true, 'unreadable_lines' => 0, 'messages' => [] }
      end

      def extract(conversation_id, compact_path, full_path)
        state = { messages: [], unreadable: 0, complete: true, full_lines: nil }
        File.open(compact_path, 'r:UTF-8') do |file|
          file.each_line.with_index { |line, index| process_line(line, index, full_path, state) }
        end
        { 'status' => 'ok', 'id' => conversation_id, 'exists' => true, 'complete' => state[:complete],
          'unreadable_lines' => state[:unreadable], 'messages' => state[:messages] }
      end

      def process_line(line, index, full_path, state)
        return if line.strip.empty?

        entry = parse_line(line)
        return mark_unreadable(state) unless entry
        return unless assistant_message?(entry)

        content = resolve_content(entry, index, full_path, state)
        return unless content.is_a?(String) && !content.empty?

        state[:messages] << { 'step_index' => entry['step_index'], 'created_at' => entry['created_at'],
                              'content' => content }
      end

      def assistant_message?(entry)
        entry['type'] == 'PLANNER_RESPONSE' && entry['source'] == 'MODEL' &&
          (entry['content'].is_a?(String) || truncated_content?(entry))
      end

      def truncated_content?(entry)
        fields = entry['truncated_fields']
        fields.is_a?(Array) && fields.include?('content')
      end

      def resolve_content(entry, index, full_path, state)
        return entry['content'] unless truncated_content?(entry)

        full_entry = read_full_entry(full_path, index, state)
        return full_entry['content'] if full_entry && full_entry['content'].is_a?(String)

        state[:complete] = false
        entry['content']
      end

      def read_full_entry(full_path, index, state)
        return nil unless full_path && File.file?(full_path)

        state[:full_lines] ||= File.readlines(full_path, encoding: 'UTF-8')
        line = state[:full_lines][index]
        line ? parse_line(line) : nil
      rescue SystemCallError, IOError
        nil
      end

      def parse_line(line)
        parsed = JSON.parse(line)
        parsed.is_a?(Hash) ? parsed : nil
      rescue JSON::ParserError
        nil
      end

      def mark_unreadable(state)
        state[:unreadable] += 1
        state[:complete] = false
      end

      def safe_log_path(conversation_id, filename)
        brain = real_existing(File.join(@app_data_dir, 'brain'))
        return nil unless brain

        candidate = File.join(brain, conversation_id, LOGS_SUBPATH, filename)
        resolved = real_existing(candidate)
        return nil unless resolved

        resolved.start_with?("#{brain}/") ? resolved : nil
      end

      def real_existing(path)
        File.realpath(path)
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        nil
      end
    end
  end
end
