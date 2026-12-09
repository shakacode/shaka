# frozen_string_literal: true

require_relative '../stalls'

module Shaka
  # Reopened here so the stall alert stays outside publication/: it reuses Publishing's keyed lookup,
  # which pages through every comment and matches only this account's own.
  class GitHub
    # Keeps this account's one stall alert on a pull request.
    module StallAlert
      # Writes `stalled` text, or, with nil, replaces this account's uncleared alert with `cleared` text.
      def stall_alert(stalled:, cleared:)
        mark = reply_mark(Stalls::ALERT_KEY)
        account = viewer
        existing = replies(nil).find { |comment| ours?(comment, mark, account) }
        return if stalled.nil? && (existing.nil? || existing['body'].to_s.include?(Stalls::Alert::CLEARED))

        content = "#{mark}\n#{publishable(stalled || cleared)}"
        verify_rendering(content)
        confirmed(write_reply(existing, content, nil), content)
      end
    end

    include StallAlert
  end
end
