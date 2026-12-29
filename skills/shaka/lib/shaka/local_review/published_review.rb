# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/review_totals'
require_relative '../review_attestation'
require_relative 'history'
require_relative 'tally'

module Shaka
  # Follow only the publisher's own chain of attested primary comments on this PR.
  module PublishedReview
    LEDGER = /\A<!-- shaka:reply:local-review-loop-[0-9a-f]{12}-[0-9a-f]{12} -->/
    PREVIOUS = /^\[Earlier attested review ledger\]\(([^\n]+)\)$/
    # Collapse preserves both the original header and the closing attestation.
    ARCHIVE = Regexp.new("#{LEDGER.source}\n#{Regexp.escape(LocalReviewHistory::MARKER)} [^\n]+\n\n" \
                         "<details>\n<summary>#{LocalReviewHistory::SUMMARY}</summary>\n\n")
    # Bound extra GitHub requests even if every rebase started a new ledger.
    LIMIT = 8

    module_function

    def read(url, github)
      chain = follow(url.to_s.strip, github)
      return if chain.empty?

      latest, *earlier = chain
      latest.merge('rounds' => chain.sum { it['commits'].to_i },
                   'incomplete' => incomplete?(chain),
                   'earlier_pending' => earlier.any? { it['pending'].positive? },
                   'earlier_council' => earlier.any? { it['council'] })
    end

    def incomplete?(chain)
      chain.any? { !it['commits'] } || !chain.last['previous'].nil?
    end

    def on_pr?(url, github)
      url.match?(ReviewTotals::COMMENT_URL) &&
        url.split('#').first.casecmp?("https://github.com/#{github.repository}/pull/#{github.number}")
    end

    def follow(url, github)
      return [] unless on_pr?(url, github)

      history = []
      LIMIT.times do
        entry = fetch(url, github, history: history.any?)
        break unless entry

        history << entry
        break unless earlier?(entry['previous'], url)

        url = entry['previous']
      end
      history
    end

    def earlier?(previous, url)
      prefix, id = url.split('#issuecomment-')
      previous.to_s.match?(ReviewTotals::COMMENT_URL) && previous.split('#').first.casecmp?(prefix) &&
        previous[/\d+\z/].to_i < id.to_i
    end

    def fetch(url, github, history:)
      comment = github.api("repos/#{github.repository}/issues/comments/#{url[/\d+\z/]}")
      return unless comment['html_url'].to_s.casecmp?(url) && own_review?(comment, github)

      body = comment['body'].gsub("\r\n", "\n")
      body = body.sub(ARCHIVE, '') if history
      read_header(body)
    rescue Error, SystemCallError
      nil
    end

    def read_header(body)
      pending = LocalReviewEvidence.pending_count(body)
      return unless pending

      # Outcome, coverage and the history link can survive even when the optional totals do not fit.
      header = body.partition('<details>').first
      totals = LocalReviewTally.read(body) || { 'pending' => pending }
      totals.merge('previous' => header[PREVIOUS, 1], 'council' => council?(header))
    end

    def own_review?(comment, github)
      comment['body'].to_s.match?(LEDGER) && ReviewAttestation.read_identified(comment['body']) &&
        comment.dig('user', 'login') == github.viewer_login
    end

    def council?(header)
      coverage = header[/^\*\*Coverage:\*\* (.*)$/, 1].to_s
      coverage.split(' · ').any? do |group|
        group.partition(', relayed by ').first.end_with?("#{LocalReviewEvidence::HOST_LABEL}T3 council delegate")
      end
    end

    private_class_method :incomplete?, :on_pr?, :follow, :earlier?, :fetch, :read_header, :own_review?, :council?
  end
end
