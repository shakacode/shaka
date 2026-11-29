# frozen_string_literal: true

require 'json'

module Shaka
  # Discovers and loads Antigravity child subagent transcripts for selected parent turns
  # without retaining any prompt, thinking, or tool-output prose.
  module AntigravitySubagents
    SUBAGENT_MARKER = 'Created the following subagent:'
    SUBAGENT_PREFIX = '\A(?:(?:Created|Completed) At:[^\n]*\r?\n)*'
    SUBAGENT_HEADER = /#{SUBAGENT_PREFIX}#{Regexp.escape(SUBAGENT_MARKER)}/
    SUBAGENT_BLOCK = /#{SUBAGENT_PREFIX}#{Regexp.escape(SUBAGENT_MARKER)}[ \t]*\r?\n[ \t]*(\{[^{}]*\})/
    SUBAGENT_GAP = 'Unreadable or missing subagent transcript'

    class << self
      def annotate(step, record)
        slots = invoke_slots(record)
        step['subagent_slots'] = slots if slots.any?
        ref = reference(record)
        step['subagent_reference'] = ref if ref
        step
      end

      def track(step, turn, slots, found)
        return [turn, Array(step['subagent_slots']).dup] if AntigravityTranscript.response?(step)
        return [turn, slots] unless step['type'] == 'GENERIC'

        ref = step['subagent_reference']
        found << [turn, ref] if slots.shift && ref
        [turn, slots]
      end

      private

      def invoke_slots(record)
        return [] unless AntigravityTranscript.response?(record) && record['tool_calls'].is_a?(Array)

        record['tool_calls'].map { |call| call.is_a?(Hash) && call['name'] == 'invoke_subagent' }
      end

      def reference(record)
        return unless record['type'] == 'GENERIC' && record['content'].is_a?(String)
        return unless record['content'].match?(SUBAGENT_HEADER)

        parse_subagent_id(record['content'][SUBAGENT_BLOCK, 1]) || :invalid
      end

      def parse_subagent_id(block)
        return unless block

        parsed = JSON.parse(block)
        id = parsed['conversationId'] if parsed.is_a?(Hash)
        id if id.is_a?(String) && id.match?(AntigravityTranscript::IDENTITY)
      rescue JSON::ParserError
        nil
      end
    end

    private

    def load_with_subagents(file, turns, all_turns)
      parent = AntigravityTranscript.new(file)
      @gaps.concat(parent.gaps)
      sources = [parent.source]
      queue = selected_subagents(parent, sources, turns, all_turns)
      collect_subagents(file, parent, sources, queue)
      sources
    end

    def selected_subagents(parent, sources, turns, all_turns)
      wanted = wanted_turns(sources, turns) unless all_turns
      parent.subagents.select do |turn, _ref|
        next wanted.include?(turn) unless all_turns

        turn?(turn) || (unreadable && false)
      end
    end

    def collect_subagents(file, parent, sources, queue)
      return if queue.empty?

      brain = parent_brain(file, parent)
      return @gaps << SUBAGENT_GAP unless brain

      traverse_subagents(brain, parent.conversation, sources, queue)
    end

    def traverse_subagents(brain, parent_id, sources, queue)
      visited = Set.new([parent_id].compact)
      until queue.empty?
        turn, ref = queue.shift
        next @gaps << SUBAGENT_GAP if ref == :invalid
        next unless visited.add?(ref)

        load_child(brain, ref, turn, sources, queue)
      end
    end

    def parent_brain(file, parent)
      brain = File.realpath(File.join(parent.app_data_dir, 'brain'))
      expected = File.join(brain, parent.conversation, '.system_generated', 'logs', File.basename(file))
      brain if !File.symlink?(file) && File.realpath(file) == expected
    rescue SystemCallError
      nil
    end

    def safe_child_file(brain, child_id)
      path = File.join(brain, child_id, '.system_generated', 'logs', 'transcript.jsonl')
      return unless File.file?(path) && !File.symlink?(path)

      path if File.realpath(path) == path
    rescue SystemCallError
      nil
    end

    def load_child(brain, child_id, turn, sources, queue)
      path = safe_child_file(brain, child_id)
      return @gaps << SUBAGENT_GAP unless path

      child = AntigravityTranscript.new(path, fixed_turn: turn)
      return @gaps << SUBAGENT_GAP if child.gaps.any? || child.source.first.empty?

      sources << child.source
      queue.concat(child.subagents)
    end
  end
end
