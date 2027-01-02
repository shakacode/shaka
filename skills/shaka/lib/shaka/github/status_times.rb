# frozen_string_literal: true

require_relative '../error'
require_relative '../public_comments/bounded_list'

module Shaka
  class GitHub
    # Dates the commit statuses `gh pr checks` lists with a zero completion time (issue #1797).
    module StatusTimes
      # GitHub keeps at most 1,000 statuses for one commit and context.
      HISTORY_PAGES = 10

      private

      # A failed read leaves the rows as GitHub listed them, so the ready time stays unknown instead of wrong.
      def with_status_times(rows, head)
        return rows unless rows.any? { |row| undated_status?(row, rows) }

        history = status_history(head)
        rows.map do |row|
          since = green_since(history, row['name']) if undated_status?(row, rows)
          since ? row.merge('completedAt' => since) : row
        end
      rescue Error => e
        warn "shaka: commit status times were not read: #{e.message.gsub(/[\r\n]+/, ' ')}"
        rows
      end

      # A status stays undated beside a check run with its name: the gate reads the later row, and GitHub requires both.
      def undated_status?(row, rows)
        row.is_a?(Hash) && row['bucket'] == 'pass' && row['completedAt'].to_s[/\A\d{4}/].to_i < 2000 &&
          rows.one? { |other| other.is_a?(Hash) && other['name'] == row['name'] }
      end

      # When the status last turned green. Workflows repost a passing status, so its newest entry is too late.
      # GitHub treats contexts that differ only in case as one.
      def green_since(history, context)
        history.select { |status| status['context'].to_s.casecmp?(context) }
               .take_while { |status| status['state'] == 'success' }.last&.fetch('created_at', nil)
      end

      # Every status posted to this commit, newest first.
      def status_history(head)
        PublicComments::BoundedList.new(self, max_pages: HISTORY_PAGES, label: 'Commit status history')
                                   .call("repos/#{@repository}/commits/#{head}/statuses")
      end
    end
  end
end
