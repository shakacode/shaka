# frozen_string_literal: true

require 'json'
require 'strscan'

module Shaka
  # Extracts invoke_subagent slot positions and creation IDs without retaining transcript prose.
  module AntigravitySubagentParser
    SUBAGENT_MARKER = 'Created the following subagent:'
    SUBAGENT_HEADER = /\A(?:(?:Created|Completed) At:[^\n]*\r?\n)*#{Regexp.escape(SUBAGENT_MARKER)}/

    module_function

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

    def invoke_slots(record)
      return [] unless AntigravityTranscript.response?(record) && record['tool_calls'].is_a?(Array)

      record['tool_calls'].map { |call| call.is_a?(Hash) && call['name'] == 'invoke_subagent' }
    end

    def reference(record)
      return unless record['type'] == 'GENERIC' && record['content'].is_a?(String)
      return unless record['content'].match?(SUBAGENT_HEADER)

      rest = record['content'].sub(SUBAGENT_HEADER, '').sub(/\A[ \t]*\r?\n[ \t]*/, '')
      parse_subagent_id(leading_json_object(rest)) || :invalid
    end

    def leading_json_object(text)
      scanner = StringScanner.new(text)
      return unless scanner.scan('{')

      scan_object_end(scanner, text)
    end

    def scan_object_end(scanner, text)
      depth = 1
      until scanner.eos?
        depth += object_depth_delta(scanner)
        return text[0, scanner.pos] if depth.zero?
      end
      nil
    end

    def object_depth_delta(scanner)
      return 0 if scanner.scan(/"(?:\\.|[^"\\])*"/) || scanner.scan(/[^{}"]+/)
      return 1 if scanner.scan('{')

      scanner.scan('}') ? -1 : 0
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

  # Loads Antigravity child subagent transcripts for selected parent turns.
  module AntigravitySubagents
    SUBAGENT_GAP = 'Unreadable or missing subagent transcript'

    def self.annotate(step, record) = AntigravitySubagentParser.annotate(step, record)
    def self.track(step, turn, slots, found) = AntigravitySubagentParser.track(step, turn, slots, found)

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

      ancestors = Set.new([parent.conversation].compact)
      initial = queue.map { |turn, ref| [turn, ref, ancestors] }
      traverse_subagents(brain, sources, initial, ancestors.dup)
    end

    def traverse_subagents(brain, sources, queue, visited)
      until queue.empty?
        turn, ref, ancestors = queue.shift
        next @gaps << SUBAGENT_GAP if ref == :invalid || ancestors.include?(ref)
        next unless visited.add?(ref)

        child = load_child(brain, ref, turn)
        next @gaps << SUBAGENT_GAP unless child

        sources << child.source
        child.subagents.each { |child_turn, nested_ref| queue << [child_turn, nested_ref, ancestors | [ref]] }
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

    def load_child(brain, child_id, turn)
      path = safe_child_file(brain, child_id)
      return unless path

      child = AntigravityTranscript.new(path, fixed_turn: turn)
      child unless child.gaps.any? || child.source.first.empty?
    end
  end
end
