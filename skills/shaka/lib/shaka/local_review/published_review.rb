# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/review_totals'
require_relative '../review_attestation'
require_relative 'tally'

module Shaka
  # Reads back the totals of the review comment a description links. Only this account's own review counts.
  module PublishedReview
    LEDGER = /\A<!-- shaka:reply:local-review-loop-[0-9a-f]{12}-[0-9a-f]{12} -->/

    module_function

    # Nil when no review is linked, or GitHub cannot say; the description then shows only the link.
    def read(url, github)
      url = url.to_s.strip
      return unless url.match?(ReviewTotals::COMMENT_URL)

      comment = github.api("repos/#{github.repository}/issues/comments/#{url[/\d+\z/]}")
      LocalReviewTally.read(comment['body']) if comment['html_url'] == url && own_review?(comment, github)
    rescue Error, SystemCallError
      nil
    end

    def own_review?(comment, github)
      comment['body'].to_s.match?(LEDGER) && ReviewAttestation.read_identified(comment['body']) &&
        comment.dig('user', 'login') == github.viewer_login
    end

    private_class_method :own_review?
  end
end
