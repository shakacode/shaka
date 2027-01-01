# frozen_string_literal: true

require 'uri'
require_relative '../error'

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze

    # The address T3 Code's own Copy link produces. Unlike t3code:// and t3-thread://, GitHub keeps it clickable.
    THREAD_LINK = %r{\Ahttps://app\.t3\.codes/threads/(?:[\w-]|%\h\h)+/(?<thread>(?:[\w-]|%\h\h)+)\z}
    LINK_PROBLEM = 'WIP chat link in T3 Code must be https://app.t3.codes/threads/ENVIRONMENT_ID/THREAD_ID for ' \
                   'the calling thread. Publish UNKNOWN when that link is unavailable.'

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    # Without a thread id in the environment, only the address shape can be checked.
    def thread_link?(value, env = {})
      thread = value.to_s[THREAD_LINK, :thread]
      id = env['T3CODE_THREAD_ID'].to_s
      !thread.nil? && (id.empty? || URI.decode_www_form_component(thread) == id)
    end

    def check_thread!(thread, env)
      raise Error, LINK_PROBLEM unless thread == 'UNKNOWN' || thread_link?(thread, env)
    end

    def check_wip!(wip, env)
      return unless wip.is_a?(Hash) && env && active?(env)

      check_thread!(wip['thread'].to_s.strip, env)

      host = wip['owner'].to_s.split('·', -1)[1]&.strip
      return if [nil, 'UNKNOWN', 'T3 Code'].include?(host)

      raise Error, 'Use T3 Code as the WIP host instead of the inner provider.'
    end
  end
end
