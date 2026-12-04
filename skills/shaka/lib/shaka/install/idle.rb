# frozen_string_literal: true

module Shaka
  module Install
    # Tells whether Shaka ran recently, so a scheduled update can wait for a quiet hour. Each helper call
    # appends to the local call log as it ends, so the log's modification time is when the last call finished.
    # A call still running has not written yet, and a call log turned off or missing reads as idle, so the
    # update proceeds as an unscheduled one would.
    module Idle
      WINDOW = 3600

      module_function

      # Returns when the last call ended, or nil when none ended within the window. A time after now, from a
      # changed clock, reads as idle so a skewed log cannot hold updates back. The clock is read after the log,
      # so a call that ends while this runs is not mistaken for a future time.
      def recent_call(env: ENV, now: nil)
        # Loaded here because the installer's own files must load without the rest of the helper.
        require_relative '../call_log'
        path = CallLog.path(env)
        return unless path

        stat = File.stat(path)
        return unless stat.file?

        last = stat.mtime
        last if (0...WINDOW).cover?((now || Time.now) - last)
      rescue SystemCallError
        nil
      end
    end
  end
end
