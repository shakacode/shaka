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

        latest = latest_end(path, now - WINDOW)
        latest if latest && now - latest < WINDOW
      rescue SystemCallError
        nil
      end

      # Records are appended as calls end, so the read grows back from the end until it reaches a record
      # that ended before the window, or the start of the file.
      def latest_end(path, start)
        size = TAIL
        loop do
          records, whole = records_in(path, size)
          return latest(records) if whole || records.any? { |record| finished(record)&.<(start) }

          size *= 4
        end
      end

      def records_in(path, size)
        text, whole = tail(path, size)
        lines = text.lines
        lines.shift unless whole
        [lines.filter_map { |line| parse(line) }, whole]
      end

      # The installer's own records are left out, so a skipped scheduled run never delays the next one.
      def latest(records)
        records.reject { |record| record['command'] == 'install' }.filter_map { |record| finished(record) }.max
      end

      def tail(path, size)
        File.open(path, 'rb') do |file|
          offset = [file.size - size, 0].max
          file.seek(offset)
          [file.read.force_encoding(Encoding::UTF_8).scrub, offset.zero?]
        end
      end

      def parse(line)
        record = JSON.parse(line)
        record if record.is_a?(Hash) && record['at'].is_a?(String)
      rescue JSON::ParserError
        nil
      end

      def finished(record)
        Time.iso8601(record['at']) + (record['duration_ms'].is_a?(Integer) ? record['duration_ms'] / 1000.0 : 0)
      rescue ArgumentError
        nil
      end
    end
  end
end
