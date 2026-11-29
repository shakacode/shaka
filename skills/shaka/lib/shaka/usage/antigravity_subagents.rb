# frozen_string_literal: true

require 'json'

module Shaka
  # Discovers and loads Antigravity child subagent transcripts for selected parent turns
  # without retaining any prompt, thinking, or tool-output prose.
  module AntigravitySubagents
    SUBAGENT_MARKER = 'Created the following subagent:'
    SUBAGENT_ID = /"conversationId"\s*:\s*"([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"/
    SUBAGENT_GAP = 'Unreadable or missing subagent transcript'

    class << self
      def annotate(step, record)
        calls = invoke_calls(record)
        step['subagent_calls'] = calls if calls.positive?
        ref = reference(record)
        step['subagent_reference'] = ref if ref
        step
      end

      def track(step, turn, pending, found)
        return [turn, step['subagent_calls'].to_i] if AntigravityTranscript.response?(step)
        return [turn, pending] unless step['type'] == 'GENERIC' && pending.positive? && step['subagent_reference']

        found << [turn, step['subagent_reference']]
        [turn, pending - 1]
      end

      private

      def invoke_calls(record)
        return 0 unless AntigravityTranscript.response?(record) && record['tool_calls'].is_a?(Array)

        record['tool_calls'].count { |call| call.is_a?(Hash) && call['name'] == 'invoke_subagent' }
      end

      def reference(record)
        return unless record['type'] == 'GENERIC' && record['content'].is_a?(String)

        content = record['content']
        subagent_id(content) || (:invalid if content.include?(SUBAGENT_MARKER))
      end

      def subagent_id(content)
        return content.split(SUBAGENT_MARKER, 2).last[SUBAGENT_ID, 1] if content.include?(SUBAGENT_MARKER)

        parsed = JSON.parse(content)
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
      collect_subagents(parent, sources, queue)
      sources
    end

    def selected_subagents(parent, sources, turns, all_turns)
      wanted = wanted_turns(sources, turns) unless all_turns
      parent.subagents.select do |turn, _ref|
        next wanted.include?(turn) unless all_turns

        turn?(turn) || (unreadable && false)
      end
    end

    def collect_subagents(parent, sources, queue)
      visited = Set.new([parent.conversation].compact)
      until queue.empty?
        turn, ref = queue.shift
        next @gaps << SUBAGENT_GAP if ref == :invalid
        next unless visited.add?(ref)

        load_child(child_file(parent.app_data_dir, ref), turn, sources, queue)
      end
    end

    def child_file(app_data_dir, child_id)
      File.join(app_data_dir, 'brain', child_id, '.system_generated', 'logs', 'transcript.jsonl')
    end

    def load_child(path, turn, sources, queue)
      child = AntigravityTranscript.new(path, fixed_turn: turn)
      return @gaps << SUBAGENT_GAP if child.gaps.any?

      sources << child.source
      queue.concat(child.subagents)
    end
  end
end
