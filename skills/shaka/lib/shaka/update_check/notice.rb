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
        return :auto if arguments == [SESSION_START]

        :antigravity if arguments == ANTIGRAVITY_START
      end

      # Antigravity pipes a camelCase SessionStart JSON payload on stdin; Claude Code uses snake_case.
      def self.detect_session_start_format(input = $stdin)
        raw = read_session_start_input(input)
        return :text unless raw && !raw.empty?

        parsed = JSON.parse(raw)
        parsed.is_a?(Hash) && parsed['hookEventName'] == 'SessionStart' ? :antigravity : :text
      rescue JSON::ParserError, IOError, SystemCallError
        :text
      end

      def self.read_session_start_input(input)
        return if input.nil? || (input.respond_to?(:tty?) && input.tty?)
        return if input.respond_to?(:wait_readable) && !input.wait_readable(0.05)

        input.read(65_536)
      end
      private_class_method :read_session_start_input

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
