# frozen_string_literal: true

module Shaka
  # Says how much review the change got and what became of the findings, linked to the review comment. The pull's
  # shaka_review holds the totals the description command read from that comment; without them only the link shows.
  module ReviewTotals
    # The totals cover only the linked comment: a rebase starts a new one, and nothing here checks which is newest.
    LABEL = '**Linked code review:**'
    COMMENT_URL = %r{\Ahttps://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/\d+#issuecomment-\d+\z}

    module_function

    # The links line refuses a malformed review URL, so this leaves one out.
    def render(content, pull)
      url = content['review'].to_s.strip
      return [] unless url.match?(COMMENT_URL)

      totals = pull&.dig('shaka_review')
      return ["#{LABEL} [review comment](#{url})"] unless totals

      # Short sentences, because the prose limits read this line too.
      ["#{LABEL} #{parts(totals, url, pull.dig('head', 'sha')).join('. ')}."]
    end

    def parts(totals, url, head)
      work = "#{count(totals['commits'], 'commit')} reviewed by #{count(totals['reviewers'], 'reviewer')}"
      ["[#{work}](#{url})", findings(totals['findings']), pending(totals['pending']),
       totals['cost']&.gsub('<', '&lt;'), older_commit(totals['head'], head)].compact
    end

    def findings(counts)
      return 'No findings' if counts.empty?

      outcomes = counts.map { |disposition, number| "#{number} #{disposition.tr('_', ' ')}" }
      "#{count(counts.values.sum, 'finding')}: #{outcomes.join(', ')}"
    end

    def pending(number)
      "**#{number} #{number == 1 ? 'needs' : 'need'} attention**" if number&.positive?
    end

    def older_commit(reviewed, head)
      "Last reviewed commit `#{reviewed[0, 7]}`" if reviewed && head && reviewed != head
    end

    def count(number, noun) = "#{number} #{noun}#{'s' unless number == 1}"

    private_class_method :parts, :findings, :pending, :older_commit, :count
  end
end
