# frozen_string_literal: true

require_relative '../error'
require_relative '../review_attestation'
require_relative 'tally'

module Shaka
  # Reads back the totals of the review a description links, and which earlier reviews they leave out: a rebase
  # starts a new ledger with its own comment. Only this account's comments count.
  module PublishedReview
    LEDGER = /\A<!-- shaka:reply:local-review-loop-[0-9a-f]{12}-[0-9a-f]{12} -->/

    module_function

    # Nil when no review is linked, or GitHub cannot say; the description then shows only the link.
    def read(url, github)
      return unless url.is_a?(String)

      reviews = own_reviews(github)
      linked = reviews.find { it['html_url'] == url.strip }
      tally = linked && LocalReviewTally.read(linked['body'])
      tally&.merge('earlier' => reviews.select { it['id'] < linked['id'] }.map { it['html_url'] })
    rescue Error, SystemCallError
      nil
    end

    def own_reviews(github)
      account = github.viewer_login
      reviews = github.issue_comments.select do |comment|
        comment.dig('user', 'login') == account && comment['body'].to_s.match?(LEDGER) &&
          ReviewAttestation.read_identified(comment['body'])
      end
      reviews.sort_by { it['id'] }
    end

    private_class_method :own_reviews
  end
end
