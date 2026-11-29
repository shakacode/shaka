# frozen_string_literal: true

require 'json'
require 'time'

module Shaka
  class UpdateCheck
    # Main moves several times a day, so the update notice waits until an update is worth interrupting a chat.
    module Notice
      COMMITS = 3
      SECONDS = 24 * 60 * 60
      # The SessionStart hook's argument: report the saved answer without any network request.
      SESSION_START = '--session-start'
      ANTIGRAVITY_START = [SESSION_START, '--format', 'antigravity'].freeze
      GUIDANCE = "Shaka suggests updating once it is #{COMMITS} commits or a day behind.".freeze

      def self.session_start_format(arguments)
        return :text if arguments == [SESSION_START]

        :antigravity if arguments == ANTIGRAVITY_START
      end

      def self.format_session_start(line, format)
        message = "Shaka update check: #{line}" if line
        return message if format == :text

        payload = message ? { 'injectSteps' => [{ 'systemMessage' => { 'systemMessage' => message } }] } : {}
        JSON.generate(payload)
      end

      # A usable count below the threshold waits unless the oldest missing commit is a day old.
      def self.wait?(ahead_by, oldest, now: Time.now)
        return false unless ahead_by.is_a?(Integer) && ahead_by.positive? && ahead_by < COMMITS

        now - Time.iso8601(oldest.to_s) < SECONDS
      rescue ArgumentError
        true
      end
    end
  end
end
