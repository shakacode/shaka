# frozen_string_literal: true

require_relative '../error'
require_relative '../wip_words'

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze

    # The address T3 Code's own Copy link produces. Unlike t3code:// and t3-thread://, GitHub keeps it clickable.
    # `:` is the only escape T3's ids need; allowing others would let %2E%2E leave the thread route.
    THREAD_LINK = %r{\Ahttps://app\.t3\.codes/threads/(?:[\w-]|%3A)+/(?<thread>(?:[\w-]|%3A)+)\z}
    LINK_PROBLEM = 'WIP chat link in T3 Code must be https://app.t3.codes/threads/ENVIRONMENT_ID/THREAD_ID for ' \
                   'the calling thread. Publish UNKNOWN when that link is unavailable.'

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    def thread_link?(value) = value.to_s.match?(THREAD_LINK)

    # Without a thread id in the environment, nothing shows whose link it is, so none is accepted.
    def calling_thread_link?(value, env)
      thread = value.to_s[THREAD_LINK, :thread]
      !thread.nil? && thread.gsub('%3A', ':') == env['T3CODE_THREAD_ID']
    end

    # Other hosts may publish their own links, but a T3 Code link comes only from the thread it names.
    def check_thread!(thread, env)
      return if thread == 'UNKNOWN' || calling_thread_link?(thread, env)

      raise Error, LINK_PROBLEM if active?(env) || thread_link?(thread)
    end

    def check_wip!(wip, env)
      return unless wip.is_a?(Hash) && env

      wip = WipWords.read_back(wip)
      check_thread!(wip['thread'].to_s.strip, env)
      return unless active?(env)

      host = wip['owner'].to_s.split('·', -1)[1]&.strip
      return if [nil, 'UNKNOWN', 'T3 Code'].include?(host)

      raise Error, 'Use T3 Code as the WIP host instead of the inner provider.'
    end
  end
end
