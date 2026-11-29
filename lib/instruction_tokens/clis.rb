# frozen_string_literal: true

require 'json'
require_relative '../../skills/shaka/lib/shaka/local_review/codex_exec'
require_relative '../../skills/shaka/lib/shaka/local_review/gemini'

module InstructionTokens
  # CLI invocations and response parsers for counting startup instruction tokens.
  #
  # The startup text is agent instructions, so a CLI might act on them. A tool call adds model requests
  # to the reported usage, so a run that uses one counts nothing: for Codex, a tool item or a second
  # answer; for Antigravity, any non-response step or a second agent_response step in stream-json
  # (since num_turns counts user turns, not model requests). Claude runs with no tools and skips user
  # config. Antigravity runs in an empty directory with slash commands disabled, --sandbox, cleared
  # ANTIGRAVITY_CONVERSATION_ID, and shell, write, read, MCP, and URL tools denied, though ambient
  # user hooks or config are not disabled. Codex has no switch that removes them all; it runs without
  # its shell, connected apps, web search, and image viewing but keeps others, such as sub-agents, so
  # give these CLIs only text you trust.
  module Clis
    Cli = Data.define(:arguments, :input_tokens, :used_tool)
    CODEX_ANSWERS = %w[agent_message reasoning].freeze # Any other Codex item is a tool call.
    CODEX_TOOLS_OFF = (%w[--disable shell_tool --disable unified_exec] + Shaka::CodexExec::TOOL_RESTRICTIONS).freeze
    AGY_STEPS = %w[user_input agent_response].freeze
    AGY_SETTINGS = JSON.generate(
      'toolPermission' => 'request-review',
      'permissions' => { 'deny' => (Shaka::LocalReviewGemini::DENY_PERMISSIONS + ['read_file(*)']).freeze }
    ).freeze

    ALL = {
      'claude' => Cli.new(
        arguments: lambda do |model, effort|
          %w[claude -p --permission-mode plan --permission-prompts none --restricted --safe-mode
             --strict-mcp-config --tools] + ['', '--model', model, '--effort', effort, '--output-format', 'json', '-']
        end,
        input_tokens: lambda do |stdout|
          usage = JSON.parse(stdout)['usage']
          %w[input_tokens cache_creation_input_tokens cache_read_input_tokens].sum { |key| usage.fetch(key) }
        end,
        used_tool: ->(stdout) { JSON.parse(stdout).fetch('num_turns', 1) > 1 }
      ),
      'codex' => Cli.new(
        arguments: lambda do |model, effort|
          %w[codex exec -s read-only --ignore-rules --ignore-user-config -c skills.include_instructions=false
             --skip-git-repo-check --json] + CODEX_TOOLS_OFF +
            ['-m', model, '-c', %(model_reasoning_effort="#{effort}"), '-']
        end,
        # Codex reports cached input inside input_tokens.
        input_tokens: lambda do |stdout|
          events(stdout).find { |event| event['type'] == 'turn.completed' }&.dig('usage', 'input_tokens')
        end,
        used_tool: lambda do |stdout|
          items = events(stdout).select { |event| event['item'] }
          answers = items.count { |e| e['type'] == 'item.completed' && e['item']['type'] == 'agent_message' }
          items.any? { |event| !CODEX_ANSWERS.include?(event['item']['type']) } || answers > 1
        end
      ),
      'agy' => Cli.new(
        arguments: lambda do |model, effort|
          ['agy', '--input-format', 'text', '--output-format', 'stream-json', '--disable-slash-commands',
           '--sandbox', '--settings', AGY_SETTINGS, '--model', model, '--effort', effort]
        end,
        # Antigravity excludes cache reads from input_tokens, like Claude.
        input_tokens: ->(stdout) { agy_input_tokens(stdout) },
        used_tool: ->(stdout) { agy_used_tool?(stdout) }
      )
    }.freeze

    def self.agy_input_tokens(stdout)
      stream = events(stdout)
      result = agy_result(stream)
      return unless agy_success?(result) && agy_single_done_response?(agy_steps(stream))

      agy_usage_tokens(result.fetch('usage'))
    end

    def self.agy_usage_tokens(usage)
      parts = [usage.fetch('input_tokens'), usage.fetch('cache_read_tokens', 0)]
      parts.sum if parts.all? { |value| value.is_a?(Integer) && !value.negative? }
    end

    def self.agy_used_tool?(stdout)
      stream = events(stdout)
      steps = agy_steps(stream)
      turns = agy_result(stream)&.fetch('num_turns', nil)
      steps.any? { |step| step.is_a?(Hash) && !AGY_STEPS.include?(step['step_type']) } ||
        agy_response_indices(steps).size > 1 || (turns.is_a?(Integer) && turns > 1)
    end

    def self.agy_result(stream)
      stream.find { |event| event['event'] == 'result' }&.fetch('result', nil)
    end

    def self.agy_steps(stream)
      stream.select { |event| event['event'] == 'step_update' }.map { |event| event['step_update'] }
    end

    def self.agy_single_done_response?(steps)
      steps.all?(Hash) && agy_response_indices(steps).one? &&
        steps.any? { |step| step['step_type'] == 'agent_response' && step['state'] == 'DONE' }
    end

    def self.agy_response_indices(steps)
      indices = steps.grep(Hash).select { |step| step['step_type'] == 'agent_response' }.map { |s| s['step_index'] }
      indices.all? { |index| index.is_a?(Integer) && !index.negative? } ? indices.uniq : []
    end

    def self.agy_success?(data)
      data.is_a?(Hash) && data['status'] == 'SUCCESS' && data['num_turns'] == 1 && data['error'].to_s.strip.empty?
    end

    # Codex repeats the id key in some tool items, such as web searches.
    def self.events(stdout)
      stdout.lines.filter_map do |line|
        stripped = line.lstrip
        JSON.parse(stripped, allow_duplicate_key: true) if stripped.start_with?('{')
      end
    end
    private_class_method :agy_input_tokens, :agy_usage_tokens, :agy_used_tool?, :agy_result, :agy_steps,
                         :agy_single_done_response?, :agy_response_indices, :agy_success?, :events
  end
end
