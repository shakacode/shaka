# frozen_string_literal: true

require_relative '../error'

module Shaka
  class FinishCheck
    # Writes the shaka/evidence status on a commit; FinishCheck includes it and supplies `@github`.
    module StatusWriter
      private

      def write(head, result, target_url)
        fields = { state: result['state'], description: result['description'], context: CONTEXT,
                   target_url: }.compact
        post = -> { @github.api("repos/#{@github.repository}/statuses/#{head}", method: 'POST', fields:) }
        # One retry: a lost write would leave the earlier result, perhaps a success, on a head that now fails.
        begin
          post.call
        rescue Error
          post.call
        end
      end

      # GitHub accepts at most 1,000 statuses per commit and context, so an unchanged result is not written again.
      # The combined status holds each context's newest status, 100 contexts a page. A failed lookup must not
      # stop a changed result from being written.
      def current?(head, result)
        combined = @github.api("repos/#{@github.repository}/commits/#{head}/status?per_page=100")
        latest = Array(combined['statuses']).find { it['context'] == CONTEXT }
        latest && latest.values_at('state', 'description') == result.values_at('state', 'description')
      rescue Error
        false
      end
    end
  end
end
