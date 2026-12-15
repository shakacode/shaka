# frozen_string_literal: true

require 'json'
require 'shellwords'
require 'time'

module Shaka
  class UpdateCheck
    # Main moves several times a day, so the update notice waits until an update is worth interrupting a chat.
    module Notice
      COMMITS = 3
      SECONDS = 24 * 60 * 60
      # The SessionStart hook's argument: report the saved answer without any network request.
      SESSION_START = '--session-start'
      GUIDANCE = "Shaka suggests updating once it is #{COMMITS} commits or a day behind.".freeze
      TOWER_GUIDANCE = 'For this Codex tower installation, inspect and install an exact revision. Follow ' \
                       'https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md'
      STDIN_LIMIT = 65_536
      STDIN_TIMEOUT = 0.25

      def self.install_update_guidance(helper)
        "Finish active Shaka chats, run #{Shellwords.escape(helper)} install --update, then start a new chat. " \
          'Continue this task with its saved helper.'
      end

      def self.pinned_release_guidance(release, towers:)
        return "Pinned release #{release}. #{TOWER_GUIDANCE}" if towers

        "Pinned release #{release}; install another version in a new directory with --take-over. " \
          'Keep this checkout for active chats and rollback.'
      end

      # Antigravity pipes a camelCase SessionStart JSON payload on stdin; Claude Code uses snake_case.
      def self.detect_session_start_format(input = $stdin)
        return :text if input.nil? || (input.respond_to?(:tty?) && input.tty?)

        payload = read_session_start_json(input)
        payload.is_a?(Hash) && payload['hookEventName'] == 'SessionStart' ? :antigravity : :text
      end

      def self.read_session_start_json(input)
        raw = +''
        deadline = monotonic_now + STDIN_TIMEOUT
        while raw.bytesize < STDIN_LIMIT && (remaining = deadline - monotonic_now).positive?
          chunk = read_chunk(input, remaining, STDIN_LIMIT - raw.bytesize)
          break unless chunk

          parsed = parse_json(raw << chunk)
          return parsed unless parsed.nil?
        end
        nil
      end
      private_class_method :read_session_start_json

      def self.monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      private_class_method :monotonic_now

      def self.read_chunk(input, timeout, limit)
        return if input.respond_to?(:wait_readable) && !input.wait_readable(timeout)

        input.respond_to?(:readpartial) ? input.readpartial(limit) : input.read(limit)
      rescue IOError, SystemCallError
        nil
      end
      private_class_method :read_chunk

      def self.parse_json(text)
        JSON.parse(text)
      rescue JSON::ParserError
        nil
      end
      private_class_method :parse_json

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
