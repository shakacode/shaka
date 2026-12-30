# frozen_string_literal: true

require 'open3'
require_relative 'usage'
require_relative '../hosts/t3_code'

module Shaka
  # T3's public usage totals cover whole days. Look up only the requested local delegate.
  class T3Session
    DRIVERS = { 'codex' => 'codex', 'claude-code' => 'claudeAgent', 'antigravity' => 'antigravity' }.freeze

    def initialize(environment)
      @environment = environment
      home = environment.fetch('T3CODE_HOME', File.expand_path('~/.t3'))
      @database = File.join(home, 'userdata/statev2.sqlite')
    end

    def file(delegate)
      return unless T3Code.active?(@environment) && DRIVERS.key?(delegate['host'])

      host, thread, run = delegate.values_at('host', 'thread', 'run')
      return unless [thread, run].all? { |id| id.is_a?(String) && !id.empty? }

      id = native_id(query(thread, run, DRIVERS.fetch(host)))
      return unless AntigravityTranscript::IDENTITY.match?(id.to_s)

      session_file(host, id)
    end

    private

    def session_file(host, id)
      return antigravity_file(id) if host == 'antigravity'

      Usage::READERS.fetch(host).session_file(id, environment: @environment)
    end

    def antigravity_file(id)
      root = @environment.fetch('ANTIGRAVITY_APP_DATA_DIR', File.expand_path('~/.gemini/antigravity-cli'))
      return unless File.absolute_path?(root)

      # The directory is the only conversation identity in this format.
      file = AntigravitySubagents.transcript_file(File.realpath(File.join(root, 'brain')), id)
      file if file && File.stat(file).nlink == 1
    rescue SystemCallError
      nil
    end

    def native_id(sql)
      return unless File.file?(@database) && File.absolute_path?(@database)

      output, _, status = Open3.capture3('sqlite3', '-init', File::NULL, '-readonly', '-json', @database,
                                         stdin_data: sql)
      return unless status.success? && !output.empty?

      rows = JSON.parse(output)
      rows.first['native'] if rows.one?
    rescue SystemCallError, JSON::ParserError
      nil
    end

    # A second attempt or turn makes whole-session attribution unsafe. Match the attempt's
    # provider thread directly, since several metadata rows can refer to one native session.
    def query(thread, run, driver)
      <<~SQL
        SELECT json_extract(p.payload_json,'$.nativeThreadRef.nativeId') AS native
        FROM orchestration_v2_projection_run_attempts a
        JOIN orchestration_v2_projection_provider_threads p
          ON p.thread_id=a.thread_id AND p.provider_thread_id=a.provider_thread_id
        JOIN orchestration_v2_projection_provider_turns t
          ON t.thread_id=a.thread_id AND t.provider_thread_id=p.provider_thread_id AND t.run_attempt_id=a.attempt_id
        WHERE a.thread_id=CAST(X'#{thread.unpack1('H*')}' AS TEXT) AND a.run_id=CAST(X'#{run.unpack1('H*')}' AS TEXT)
          AND a.status='completed' AND t.status='completed' AND a.provider='#{driver}' AND p.driver=a.provider
          AND json_extract(p.payload_json,'$.nativeThreadRef.driver')=p.driver
          AND json_extract(p.payload_json,'$.nativeThreadRef.strength')='strong'
          AND json_extract(p.payload_json,'$.forkedFrom') IS NULL
          AND (SELECT count(*) FROM orchestration_v2_projection_run_attempts WHERE thread_id=a.thread_id)=1
          AND (SELECT count(*) FROM orchestration_v2_projection_provider_turns WHERE thread_id=a.thread_id)=1;
      SQL
    end
  end
end
