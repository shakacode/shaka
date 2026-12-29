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
      url = url.to_s.strip
      return unless on_pr?(url, github)

      current = fetch(url, github)
      return unless current

      chain = follow(current, url, github)
      history = chain.select { it.key?('commits') }
      combine(history, incomplete: history.size < chain.size || !chain.last['previous'].nil?)
    end

    def on_pr?(url, github)
      url.match?(ReviewTotals::COMMENT_URL) &&
        url.split('#').first.casecmp?("https://github.com/#{github.repository}/pull/#{github.number}")
    end

    def follow(current, url, github)
      history = [current]
      while (previous = history.last['previous'])
        break if history.size >= LIMIT || !earlier?(previous, url)

        earlier = fetch(previous, github, history: true)
        break unless earlier

        history << earlier
        url = previous
      end
      history
    end

    def earlier?(previous, url)
      prefix, id = url.split('#issuecomment-')
      previous.match?(ReviewTotals::COMMENT_URL) && previous.split('#').first.casecmp?(prefix) &&
        previous[/\d+\z/].to_i < id.to_i
    end

    def fetch(url, github, history: false)
      comment = github.api("repos/#{github.repository}/issues/comments/#{url[/\d+\z/]}")
      return unless comment['html_url'].to_s.casecmp?(url) && own_review?(comment, github)

      body = comment['body'].gsub("\r\n", "\n")
      body = body.sub(ARCHIVE, '') if history
      read_header(body, history:)
    rescue Error, SystemCallError
      nil
    end

    def read_header(body, history:)
      header = body.partition('<details>').first
      totals = LocalReviewTally.read(body)
      return totals.merge(metadata(header, totals)) if totals

      # The publisher fits the earlier link before trying to add the optional tally.
      { 'previous' => header[PREVIOUS, 1] } if history && header.match?(LocalReviewEvidence::OUTCOME)
    end

    def own_review?(comment, github)
      comment['body'].to_s.match?(LEDGER) && ReviewAttestation.read_identified(comment['body']) &&
        comment.dig('user', 'login') == github.viewer_login
    end

    # The generated header precedes all quoted reports. Older tallies lack names and completions.
    def metadata(header, totals)
      completed = header[/^\*\*Commits reviewed:\*\* .*\((\d+) completed\)$/, 1]&.to_i
      names = reviewer_names(header, totals['reviewers'], completed)
      coverage = header[/^\*\*Coverage:\*\* (.*)$/, 1].to_s
      { 'previous' => header[PREVIOUS, 1], 'completed' => completed, 'names' => names,
        'council' => council?(coverage) }
    end

    def council?(coverage)
      coverage.split(' · ').any? do |group|
        group.partition(', relayed by ').first.end_with?("#{LocalReviewEvidence::HOST_LABEL}T3 council delegate")
      end
    end

    # The commit table includes reviewers who only reviewed earlier commits in this ledger.
    def reviewer_names(header, count, completed)
      table = header.partition("**Reviewed commits:**\n\n").last
      names = table.lines.flat_map do |row|
        cell = row.split(' | ')[1].to_s
        cell.scan(/(?:\A| · )([^\s|]+): \d+/).flatten.map(&:downcase)
      end
      names.uniq if names.size == completed && names.uniq.size == count
    end

    def combine(history, incomplete:)
      latest = history.first.merge('incomplete' => incomplete)
      return latest if history.one?

      latest.merge(sums(history), 'cost' => total_cost(history),
                                  'reviewers' => reviewers(history), 'completed' => completed(history),
                                  'earlier_council' => history.drop(1).any? { it['council'] })
    end

    def sums(history)
      totals = %w[commits nits pending].to_h { |key| [key, history.sum { it[key] }] }
      totals['findings'] = history.map { it['findings'] }.reduce { |a, b| a.merge(b) { |_, x, y| x + y } }
      totals
    end

    def reviewers(history) = (history.flat_map { it['names'] }.uniq.size if history.all? { it['names'] })

    def completed(history) = (history.sum { it['completed'] } if history.all? { it['completed'] })

    # Never turn mixed, partial or missing prices into an exact amount.
    def total_cost(history)
      prices = history.map { it['cost'].to_s.match(/\A\$([\d,]+\.\d\d) (.+)\z/) }
      return 'Total cost unknown' unless prices.all? && prices.map { it[2] }.uniq.one?

      cents = prices.sum { it[1].delete(',.').to_i }
      price(cents, prices.first[2])
    end

    def price(cents, kind)
      dollars, remainder = cents.divmod(100)
      format('$%<usd>d.%<cents>02d %<kind>s', usd: dollars, cents: remainder, kind:)
    end

    private_class_method :on_pr?, :follow, :sums, :earlier?, :fetch, :read_header, :own_review?, :metadata,
                         :reviewer_names, :combine, :reviewers, :completed, :total_cost, :price
  end
end
