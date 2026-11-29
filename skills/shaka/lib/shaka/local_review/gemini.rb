# frozen_string_literal: true

require 'json'
require 'pathname'
require 'time'
require_relative '../reviewer_settings'
require_relative '../usage/antigravity_usage'

module Shaka
  # Runs Antigravity CLI (`agy`) in an isolated read-only print invocation for local reviews.
  module LocalReviewGemini
    DENY_PERMISSIONS = %w[command(*) write_file(*) mcp(*) call_mcp_tool(*)
                          read_url(*) execute_url(*) download_url(*)].freeze
    ALLOW_EXPORT_TOOLS = %w[read_file].freeze
    USAGE_FIELDS = %w[conversation_id status duration_seconds num_turns usage effort timestamp].freeze

    private

    def gemini(prompt)
      ReviewerSettings.refuse!(ReviewerSettings.notices('google/gemini', effort:)) if effort
      executable = reviewer_executable('agy')
      return missing('agy') unless executable

      output, stderr, status = gemini_process(executable, prompt)
      return process_failure('agy -p', status, stderr, output) unless status&.success?

      gemini_result(output)
    rescue JSON::ParserError
      invalid('agy -p returned malformed JSON', output)
    end

    def gemini_process(executable, prompt)
      args = [executable, '--input-format', 'text', '--output-format', 'json', '--sandbox',
              '--disable-slash-commands', '--settings', gemini_settings]
      args.push('--model', @options[:model]) if @options[:model]
      args.push('--effort', effort) if effort
      # Clear parent Antigravity session ID so nested reviews stay isolated in their own conversation.
      reviewer_process(args, prompt, env: { 'ANTIGRAVITY_CONVERSATION_ID' => nil })
    end

    # Never pass --add-dir for the commit export: agy loads AGENTS.md rules from added directories.
    # Force toolPermission to request-review so a user's always-proceed setting cannot bypass prompts.
    def gemini_settings
      permissions = { 'deny' => DENY_PERMISSIONS }
      export = @options[:commit_export]
      permissions['allow'] = ALLOW_EXPORT_TOOLS.map { |tool| "#{tool}(#{export}/**)" } if export
      JSON.generate('toolPermission' => 'request-review', 'permissions' => permissions)
    end

    def gemini_result(output)
      result = JSON.parse(output)
      return invalid('agy -p returned non-object JSON', output) unless result.is_a?(Hash)
      return failure('agy -p reported an error', output) if gemini_error?(result)
      return invalid('agy -p returned no review', output) unless valid_gemini_result?(result)

      capture_gemini_usage(result)
      File.write(@report, result.fetch('response'))
      nil
    end

    def gemini_error?(result)
      result['status'] != 'SUCCESS' || (result['error'].is_a?(String) && !result['error'].strip.empty?)
    end

    def valid_gemini_result?(result) = result['response'].is_a?(String) && !result['response'].strip.empty?

    def capture_gemini_usage(result)
      meta = gemini_transcript_metadata(result['conversation_id'])
      single_model, observed = gemini_model_attribution(result, meta)
      @options[:observed_model] = observed if observed
      return unless @options.fetch(:capture_usage, true)

      @options[:usage] = save_usage(JSON.generate(scoped_gemini_usage(result, single_model, meta)))
    end

    def scoped_gemini_usage(result, single_model, meta)
      scoped = result.slice(*USAGE_FIELDS).merge('shaka_usage_scope' => 'independent_call')
      scoped['model'] = single_model if single_model
      scoped['timestamp'] ||= meta[:timestamp] || Time.now.utc.iso8601
      scoped
    end

    def gemini_model_attribution(result, meta)
      return [nil, nil] if meta[:incomplete]

      models = ([AntigravityTranscript.model(result)] + Array(meta[:models])).compact.uniq.sort
      return [models.first, models.first] if models.one?

      [nil, models.size > 1 ? "shared: #{models.join(', ')}" : nil]
    end

    # `agy --output-format json` omits the routed model ID; read only safe metadata from its transcript.
    def gemini_transcript_metadata(conversation_id)
      path = gemini_transcript_path(conversation_id)
      return {} unless path

      steps, skipped = AntigravityTranscript.steps(path)
      return { incomplete: true } if skipped.positive?

      counted = steps.select { |step| AntigravityTranscript.counted?(step) }
      models = counted.map { |step| AntigravityTranscript.model(step) }
      { models: models.compact.uniq.sort, incomplete: models.any?(&:nil?),
        timestamp: gemini_transcript_timestamp(steps) }
    rescue SystemCallError
      {}
    end

    def gemini_transcript_timestamp(steps)
      steps.reverse_each.filter_map do |step|
        value = step['created_at']
        value if value.is_a?(String) && !value.strip.empty?
      end.first
    end

    def gemini_transcript_path(conversation_id)
      return unless conversation_id.is_a?(String) && conversation_id.match?(AntigravityTranscript::IDENTITY)

      candidates = gemini_app_data_dirs.map do |dir|
        File.join(dir, 'brain', conversation_id, '.system_generated', 'logs', 'transcript.jsonl')
      end
      candidates.find { |path| File.file?(path) }
    end

    def gemini_app_data_dirs
      dirs = []
      env_dir = ENV.fetch('ANTIGRAVITY_APP_DATA_DIR', nil)
      dirs << env_dir if env_dir.is_a?(String) && Pathname.new(env_dir).absolute?
      home = Dir.home
      dirs.concat(%w[antigravity-cli antigravity].map { |app| File.join(home, '.gemini', app) })
    rescue ArgumentError
      dirs
    end
  end
end
