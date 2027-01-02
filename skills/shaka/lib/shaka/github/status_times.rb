# frozen_string_literal: true

require 'time'
require_relative '../error'

module Shaka
  class GitHub
    # Dates the commit statuses `gh pr checks` lists with a zero completion time (issue #1797).
    module StatusTimes
      HISTORY_PAGE = 100
      # GitHub keeps at most 1,000 statuses for one commit and context.
      HISTORY_PAGES = 10

      private

      # A failed read leaves the rows as GitHub listed them, so the ready time stays unknown instead of wrong.
      def with_status_times(rows, head)
        return rows unless rows.any? { |row| untimed_pass?(row) }

        history = status_history(head)
        rows.map do |row|
          since = green_since(history, row['name']) if untimed_pass?(row)
          since ? row.merge('completedAt' => since) : row
        end
      rescue Error
        rows
      end

      def untimed_pass?(row)
        row.is_a?(Hash) && row['bucket'] == 'pass' && row['completedAt'].to_s[/\A\d{4}/].to_i < 2000
      end

      # When the status last turned green. Workflows repost a passing status, so its newest entry is too late.
      def green_since(history, context)
        history.select { |status| status['context'] == context }
               .take_while { |status| status['state'] == 'success' }.last&.fetch('created_at', nil)
      end

      # Every status posted to this commit, newest first.
      def status_history(head)
        history = []
        1.upto(HISTORY_PAGES) do |page|
          batch = api_list("repos/#{@repository}/commits/#{head}/statuses?per_page=#{HISTORY_PAGE}&page=#{page}")
          history.concat(batch.grep(Hash))
          return history if batch.size < HISTORY_PAGE
        end
        raise Error, "GitHub reported more than #{HISTORY_PAGE * HISTORY_PAGES} statuses for one commit."
      end
    end
  end
end
