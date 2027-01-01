# frozen_string_literal: true

require 'time'

module Shaka
  # Claude's result object records how long the call took but no clock time. Shaka stamps the end when it
  # saves the result, so the start follows from the two.
  module ClaudePrintInterval
    def self.started_at(record)
      duration = record['duration_ms']
      return unless duration.is_a?(Integer) && duration >= 0 && record['timestamp'].is_a?(String)

      (Time.iso8601(record['timestamp']) - Rational(duration, 1000)).utc.iso8601
    rescue ArgumentError
      nil
    end
  end
end
