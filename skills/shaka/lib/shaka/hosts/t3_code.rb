# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    def check_wip!(wip, env)
      return unless wip.is_a?(Hash) && env && active?(env)
      return if wip['thread'].to_s.strip == 'UNKNOWN'

      raise Error, 'WIP chat link is unavailable in T3 Code. Publish UNKNOWN.'
    end

    def host_label(inner = nil)
      inner.to_s.empty? ? 'T3 Code' : "T3 Code (#{inner})"
    end
  end
end
