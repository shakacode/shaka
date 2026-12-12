# frozen_string_literal: true

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    def host_label(inner = nil)
      inner.to_s.empty? ? 'T3 Code' : "T3 Code (#{inner})"
    end
  end
end
