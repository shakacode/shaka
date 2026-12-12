# frozen_string_literal: true

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze
    THREAD = /\A[A-Za-z0-9][A-Za-z0-9:._-]{0,199}\z/

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    def thread_id(env)
      id = env['T3CODE_THREAD_ID']
      id if id.is_a?(String) && id.ascii_only? && id.match?(THREAD)
    end

    def host_label(inner = nil)
      inner.to_s.empty? ? 'T3 Code' : "T3 Code (#{inner})"
    end

    def call_log_fields(env)
      return {} unless active?(env)

      thread = thread_id(env)
      thread ? { 'outer_host' => 't3-code', 'outer_session' => thread } : { 'outer_host' => 't3-code' }
    end
  end
end
