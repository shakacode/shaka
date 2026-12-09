# frozen_string_literal: true

require_relative '../stalls'

module Shaka
  # Reopened here so the stall alert stays outside publication/: it reuses Publishing's keyed lookup,
  # which pages through every comment and matches only this account's own.
  class GitHub
    # Keeps this account's one stall alert on a pull request.
    module StallAlert
      # Writes `stalled` text, or, with nil, replaces this account's uncleared alert with `cleared` text.
      # Text identical to the stored alert is not written again.
      def stall_alert(stalled:, cleared:)
        mark = reply_mark(Stalls::ALERT_KEY)
        existing = own_stall_alert(mark)
        cleared_mark = "#{mark}\n#{Stalls::Alert::CLEARED}"
        return if stalled.nil? && (existing.nil? || existing['body'].to_s.start_with?(cleared_mark))

        content = "#{mark}\n#{publishable(stalled || cleared)}"
        return existing if existing&.fetch('body', nil) == content

        verify_rendering(content)
        confirmed(write_reply(existing, content, nil), content)
      end

      private

      def own_stall_alert(mark)
        account = viewer
        replies(nil).find { |comment| ours?(comment, mark, account) }
      end
    end

    include StallAlert
  end
end
