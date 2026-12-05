# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative '../repository_config/review_schema'
require_relative '../usage/opencode_usage'

module Shaka
  # Runs a reviewer's model through `opencode run` in a private server that loads no candidate settings.
  module LocalReviewOpencode
    ENGINE = 'opencode'
    AGENT = 'shaka-review'
    TITLE = 'Shaka local review'
    READ_TOOLS = %w[read glob grep].freeze
    # The shared background service ignores the caller's environment, so these take effect only
    # with --standalone. Agent rules apply after global ones, so global settings cannot widen them.
    ENVIRONMENT = { 'OPENCODE_DISABLE_PROJECT_CONFIG' => 'true', 'OPENCODE_SESSION_ID' => nil }.freeze

    def self.engine?(options) = options[:engine] == ENGINE

    def self.validate!(options)
      model = options[:model]
      raise Error, 'engine opencode requires a model' if model.to_s.strip.empty?
      raise Error, 'An OpenCode model must not name a variant; set the effort instead' if model.include?('#')

      RepositoryConfig::ReviewSchema.effort_level!(options[:effort], '--effort') if options[:effort]
    end

    # Denying every action also denies shell, edit, web, MCP, subagent, skill, and external directory access.
    def self.configuration
      rules = [{ 'action' => '*', 'resource' => '*', 'effect' => 'deny' }] +
              READ_TOOLS.map { |action| { 'action' => action, 'resource' => '*', 'effect' => 'allow' } }
      JSON.generate('agents' => { AGENT => { 'description' => 'Read-only Shaka reviewer', 'mode' => 'primary',
                                             'permissions' => rules } })
    end

    def self.arguments(executable, model:, effort:)
      [executable, 'run', '--standalone', '--archived', '--format', 'json', '--agent', AGENT, '--title', TITLE,
       '--model', [model, effort].compact.join('#')]
    end

    private

    def opencode(prompt)
      executable = reviewer_executable('opencode')
      return missing('opencode') unless executable

      output, stderr, status = opencode_process(executable, prompt)
      return process_failure('opencode run', status, stderr, output) unless status&.success?

      opencode_result(opencode_events(output), output)
    rescue JSON::ParserError
      invalid('opencode run returned malformed JSON', output)
    end

    # Run inside the commit export, when there is one, so the read tools reach only the reviewed commit.
    def opencode_process(executable, prompt)
      LocalReviewOpencode.validate!(@options)
      args = LocalReviewOpencode.arguments(executable, model: @options[:model], effort:)
      env = LocalReviewOpencode::ENVIRONMENT.merge('OPENCODE_CONFIG_CONTENT' => LocalReviewOpencode.configuration)
      reviewer_process(args, prompt, env:, chdir: @options[:commit_export] || @root)
    end

    def opencode_events(output)
      events = output.lines.reject { |line| line.strip.empty? }.map { |line| JSON.parse(line) }
      raise JSON::ParserError, 'event is not an object' unless events.all?(Hash)

      events
    end

    def opencode_result(events, output)
      return failure('opencode run reported an error', output) if events.any? { |event| event['type'] == 'error' }

      message = final_message(events)
      return invalid('opencode run returned no finished review', output) unless message

      text = opencode_text(events, message)
      return invalid('opencode run returned no review', output) if text.strip.empty?

      capture_opencode_usage(events)
      File.write(@report, text)
      nil
    end

    # The review is the message whose step ended the run; a last step that called tools ran out first.
    def final_message(events)
      part = events.reverse.find { |event| event['type'] == 'step_finish' }&.fetch('part', nil)
      part['messageID'] if part.is_a?(Hash) && part['reason'] == 'stop'
    end

    def opencode_text(events, message)
      parts = events.filter_map { |event| event['part'] if event['type'] == 'text' && event['part'].is_a?(Hash) }
      parts.select { |part| part['messageID'] == message }.map { |part| part['text'] }.grep(String).join("\n")
    end

    # Usage and the model come from the stored session, never from the request.
    def capture_opencode_usage(events)
      return unless @options.fetch(:capture_usage, true)

      session = events.map { |event| event['sessionID'] }.find { |id| id.is_a?(String) && id.match?(OpencodeUsage::SESSION) }
      return unless session

      @options[:usage] = "session:#{session}"
      @options[:observed_model] = opencode_model(@options[:usage])
    end

    def opencode_model(source)
      models = OpencodeUsage.new([source], [], all_turns: true).responses.values.map do |response|
        provider, _configured, model, = response['configuration']
        [provider, model].compact.join('/') if model
      end
      models.compact.uniq.then { |names| names.first if names.one? }
    end
  end
end
