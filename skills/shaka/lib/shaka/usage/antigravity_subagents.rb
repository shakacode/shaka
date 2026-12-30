# frozen_string_literal: true

require 'json'
require 'strscan'

module Shaka
  # Extracts invoke_subagent slot positions and creation IDs without retaining transcript prose.
  module AntigravitySubagentParser
    SUBAGENT_MARKER = 'Created the following subagent:'
    SUBAGENT_HEADER = /\A(?:(?:Created|Completed) At:[^\n]*\r?\n)*#{Regexp.escape(SUBAGENT_MARKER)}/
    JSON_TOKEN = /"(?:\\.|[^"\\])*"|[^{}"]+|\{|\}/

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
        token = scanner.scan(JSON_TOKEN)
        return unless token

        depth += brace_delta(token)
        return text.byteslice(0, scanner.pos) if depth.zero?
      end
      nil
    end

    def brace_delta(token)
      return 1 if token == '{'
      return -1 if token == '}'

      0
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

    def self.delegate_gaps(steps)
      return ['Ambiguous delegate turns'] unless steps.one? { |step| AntigravityTranscript.user_input?(step) }

      steps.any? { |step| step['nested'] } ? [SUBAGENT_GAP] : []
    end

    def self.annotate(step, record) = AntigravitySubagentParser.annotate(step, record)
    def self.track(step, turn, slots, found) = AntigravitySubagentParser.track(step, turn, slots, found)

    def self.transcript_file(brain, child_id)
      path = File.join(brain, child_id, '.system_generated', 'logs', 'transcript.jsonl')
      return unless File.file?(path) && !File.symlink?(path)

      path if File.realpath(path) == path
    rescue SystemCallError
      nil
    end

    private

    def load_with_subagents(file, turns, all_turns)
      parent = AntigravityTranscript.new(file, subagents: @include_subagents)
      @gaps.concat(parent.gaps)
      @source_kind = parent.gaps.empty? ? :transcript : :unavailable
      sources = [parent.source]
      selected = selected_subagents(parent, sources, turns, all_turns)
      collect_subagents(file, parent, sources, selected)
      sources
    end

    def selected_subagents(parent, sources, turns, all_turns)
      wanted = wanted_turns(sources, turns) unless all_turns
      parent.subagents.select do |turn, _ref|
        next wanted.include?(turn) unless all_turns

        turn?(turn) || (unreadable && false)
      end
    end

    def collect_subagents(file, parent, sources, selected)
      return if selected.empty?

      brain = parent_brain(file, parent)
      return @gaps << SUBAGENT_GAP unless brain

      state = parent.conversation ? { parent.conversation => :visiting } : {}
      stack = selected.reverse_each.map { |turn, ref| [:enter, ref, turn] }
      traverse_stack(brain:, sources:, stack:, state:)
    end

    def traverse_stack(context)
      until context[:stack].empty?
        action, ref, turn = context[:stack].pop
        next context[:state][ref] = :visited if action == :exit

        enter_subagent(ref, turn, context)
      end
    end

    def enter_subagent(ref, turn, context)
      status = context[:state][ref]
      return @gaps << SUBAGENT_GAP if ref == :invalid || status == :visiting
      return if status == :visited

      context[:state][ref] = :visiting
      context[:stack] << [:exit, ref, turn]
      enqueue_child(ref, turn, context)
    end

    def enqueue_child(ref, turn, context)
      child = load_child(context[:brain], ref, turn)
      return @gaps << SUBAGENT_GAP unless child

      context[:sources] << child.source
      child.subagents.reverse_each { |child_turn, nested_ref| context[:stack] << [:enter, nested_ref, child_turn] }
    end

    def parent_brain(file, parent)
      brain = File.realpath(File.join(parent.app_data_dir, 'brain'))
      expected = File.join(brain, parent.conversation, '.system_generated', 'logs', File.basename(file))
      brain if !File.symlink?(file) && File.realpath(file) == expected
    rescue SystemCallError
      nil
    end

    def load_child(brain, child_id, turn)
      path = AntigravitySubagents.transcript_file(brain, child_id)
      return unless path

      child = AntigravityTranscript.new(path, fixed_turn: turn)
      child unless child.gaps.any? || child.source.first.empty?
    end
  end
end
