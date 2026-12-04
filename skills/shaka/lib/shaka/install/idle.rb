# frozen_string_literal: true

require 'json'
require 'time'

module Shaka
  module Install
    # Reads the end of the local call log to tell whether Shaka ran recently, so a scheduled update can
    # wait for a quiet hour. A call still running has no record yet, and a call log turned off or missing
    # reads as idle, so the update proceeds as an unscheduled one would.
    module Idle
      WINDOW = 3600
      TAIL = 65_536

      module_function

      # Returns the end time of the latest call within the window, or nil when none ended there.
      def recent_call(env: ENV, now: Time.now)
        # Loaded here because the installer's own files must load without the rest of the helper.
        require_relative '../call_log'
        path = CallLog.path(env)
        return unless path && File.file?(path)

        ends = tail(path).lines.filter_map { |line| ended(line) }
        latest = ends.max
        latest if latest && now - latest < WINDOW
      rescue SystemCallError
        nil
      end

      def tail(path)
        File.open(path, 'rb') do |file|
          file.seek([file.size - TAIL, 0].max)
          file.read.force_encoding(Encoding::UTF_8).scrub
        end
      end

      # The installer's own records are left out, so a skipped scheduled run never delays the next one.
      def ended(line)
        record = JSON.parse(line)
        return unless record.is_a?(Hash) && record['command'] != 'install' && record['at'].is_a?(String)

        Time.iso8601(record['at']) + (record['duration_ms'].is_a?(Integer) ? record['duration_ms'] / 1000.0 : 0)
      rescue JSON::ParserError, ArgumentError
        nil
      end
    end
  end
end
