# frozen_string_literal: true

require 'json'
require 'pathname'
require_relative 'client'

module Shaka
  module AntigravityTowers
    # Reads assistant-authored visible messages from an Antigravity conversation's local transcript.
    # Filters to PLANNER_RESPONSE (MODEL) content so user input and tool outputs cannot spoof setup records.
    class Transcript
      LOGS_SUBPATH = '.system_generated/logs'
      COMPACT = 'transcript.jsonl'
      FULL = 'transcript_full.jsonl'

      def initialize(app_data_dir:) = (@app_data_dir = app_data_dir)

      def self.from_env(environment)
        dir = environment['ANTIGRAVITY_APP_DATA_DIR'].to_s.strip
        new(app_data_dir: dir.empty? ? File.join(environment['HOME'] || Dir.home, '.gemini/antigravity') : dir)
      end

      def read(conversation_id)
        raise Client::Failure, 'invalid_conversation_id' unless Client.valid_id?(conversation_id)

        compact_path = safe_log_path(conversation_id, COMPACT)
        return missing_result(conversation_id) unless compact_path

        extract(conversation_id, compact_path, safe_log_path(conversation_id, FULL))
      rescue SystemCallError, IOError, EncodingError
        { 'status' => 'error', 'reason' => 'transcript_unreadable' }
      end

      private

      # A missing transcript cannot prove the absence of a recorded setup, so complete is false.
      def missing_result(conversation_id)
        { 'status' => 'ok', 'id' => conversation_id, 'exists' => false,
          'complete' => false, 'unreadable_lines' => 0, 'messages' => [] }
      end

      def extract(conversation_id, compact_path, full_path)
        state = { indexed: {}, unreadable: 0, complete: true, full_index: nil }
        File.open(compact_path, 'r:UTF-8') { |file| file.each_line { |line| process_line(line, full_path, state) } }
        { 'status' => 'ok', 'id' => conversation_id, 'exists' => true, 'complete' => state[:complete],
          'unreadable_lines' => state[:unreadable], 'messages' => state[:indexed].sort.map(&:last) }
      end

      def process_line(line, full_path, state)
        entry = parse_line(line)
        return if entry == :blank
        return mark_unreadable(state) unless entry.is_a?(Hash)
        return unless model_planner_row?(entry)
        return mark_unreadable(state) if malformed_content?(entry)

        append_message(entry, resolve_content(entry, full_path, state), state)
      end

      def append_message(entry, content, state)
        return unless content.is_a?(String) && !content.empty?

        step = entry['step_index']
        return mark_unreadable(state) unless step.is_a?(Integer) && step >= 0

        state[:indexed][step] = { 'step_index' => step, 'created_at' => entry['created_at'], 'content' => content }
      end

      def model_planner_row?(entry) = entry['type'] == 'PLANNER_RESPONSE' && entry['source'] == 'MODEL'
      def malformed_content?(entry) = !entry['content'].nil? && !entry['content'].is_a?(String)
      def truncated_content?(entry) = entry['truncated_fields'].then { |f| f.is_a?(Array) && f.include?('content') }

      def resolve_content(entry, full_path, state)
        return entry['content'] unless truncated_content?(entry)

        step = entry['step_index']
        recovered = step.is_a?(Integer) ? full_index(full_path, state)[step] : nil
        return recovered if recovered.is_a?(String) && !recovered.empty?

        state[:complete] = false
      end

      def full_index(path, state) = state[:full_index] ||= path && File.file?(path) ? load_full_index(path) : {}

      def load_full_index(full_path)
        File.readlines(full_path, encoding: 'UTF-8').each_with_object({}) do |line, index|
          entry = parse_line(line)
          next if entry == :blank
          return {} unless entry.is_a?(Hash)

          record_full_entry(index, entry) if entry['step_index'].is_a?(Integer) && model_planner_row?(entry)
        end
      rescue SystemCallError, IOError, EncodingError
        {}
      end

      def record_full_entry(index, entry)
        step = entry['step_index']
        return index[step] = :ambiguous if malformed_content?(entry) || truncated_content?(entry)
        return unless entry['content'].is_a?(String)

        prior = index[step]
        index[step] = prior && prior != entry['content'] ? :ambiguous : entry['content']
      end

      def parse_line(line)
        return :invalid unless line.valid_encoding?
        return :blank if line.strip.empty?

        parsed = JSON.parse(line)
        parsed.is_a?(Hash) ? parsed : :invalid
      rescue JSON::ParserError
        :invalid
      end

      def mark_unreadable(state)
        state[:unreadable] += 1
        state[:complete] = false
      end

      def safe_log_path(conversation_id, filename)
        raise Client::Failure, 'invalid_transcript_path' unless Pathname.new(@app_data_dir.to_s).absolute?
        return nil unless (brain = real_existing(File.join(@app_data_dir, 'brain')))

        conv_dir = File.join(brain, conversation_id)
        candidate = File.join(conv_dir, LOGS_SUBPATH, filename)
        return nil unless File.exist?(candidate) || File.symlink?(candidate)

        verify_inside_conversation(conv_dir, candidate)
      end

      def verify_inside_conversation(conv_dir, candidate)
        resolved = real_existing(candidate)
        inside = real_existing(conv_dir) == conv_dir && resolved&.start_with?("#{conv_dir}/") && File.file?(resolved)
        raise Client::Failure, 'invalid_transcript_path' unless inside

        resolved
      end

      def real_existing(path)
        File.realpath(path)
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        nil
      end
    end
  end
end
