# frozen_string_literal: true

module Shaka
  # Says how much review the change got and what became of the findings, linked to the review comment. The pull's
  # shaka_review holds the totals the description command read from that comment; without them only the link shows.
  module ReviewTotals
    LABEL = '**Code review:**'
    COMMENT_URL = %r{\Ahttps://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/\d+#issuecomment-\d+\z}

    module_function

    # The links line refuses a malformed review URL, so this leaves one out.
    def render(content, pull)
      url = content['review'].to_s.strip
      return [] unless url.match?(COMMENT_URL)

      totals = pull&.dig('shaka_review')
      return ["#{LABEL} [review comment](#{url})"] unless totals

      ["#{LABEL} #{parts(totals, url, pull.dig('head', 'sha')).join(' · ')}"]
    end

    def parts(totals, url, head)
      work = "#{count(totals['rounds'], 'round')} by #{count(totals['reviewers'], 'reviewer')}"
      ["[#{work}](#{url})", findings(totals['findings']), pending(totals['pending']),
       totals['cost']&.gsub('<', '&lt;'), older_commit(totals['head'], head), earlier(totals['earlier'])].compact
    end

    def findings(counts)
      return 'no findings' if counts.empty?

      outcomes = counts.map { |disposition, number| "#{number} #{disposition.tr('_', ' ')}" }
      "#{count(counts.values.sum, 'finding')} (#{outcomes.join(', ')})"
    end

    def pending(number)
      "**#{number} #{number == 1 ? 'needs' : 'need'} attention**" if number&.positive?
    end

    def older_commit(reviewed, head)
      "last reviewed commit `#{reviewed[0, 7]}`" if reviewed && head && reviewed != head
    end

    def earlier(urls)
      return if urls.empty?
      return "not counting [an earlier review](#{urls.first})" if urls.one?

      "not counting earlier reviews #{urls.map.with_index(1) { |url, index| "[#{index}](#{url})" }.join(', ')}"
    end

    def count(number, noun) = "#{number} #{noun}#{'s' unless number == 1}"

    private_class_method :parts, :findings, :pending, :older_commit, :earlier, :count
  end
end
