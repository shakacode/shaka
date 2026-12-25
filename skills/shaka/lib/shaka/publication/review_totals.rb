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

    # What a reader needs to decide whether to open the review comes first.
    def parts(totals, url, head)
      work = "#{count(totals['commits'], 'commit')} reviewed by #{count(totals['reviewers'], 'reviewer')}"
      [pending(totals['pending']), findings(totals['findings'], totals['pending']), nits(totals['nits']),
       "[#{work}](#{url})", totals['cost']&.gsub('<', '&lt;'), older_commit(totals['head'], head)].compact
    end

    def pending(number)
      "**#{count(number, 'finding')} #{number == 1 ? 'needs' : 'need'} attention**" if number.positive?
    end

    # The review comment calls an unsettled documented defect or risk unassessed.
    def findings(counts, pending)
      return 'No defects or risks found' if counts.empty?

      total = counts.values.sum
      outcomes = counts.map { |status, number| "#{number} #{status.sub('documented', 'unassessed').tr('_', ' ')}" }
      noun = total == 1 ? '1 defect or risk' : "#{total} defects and risks"
      resolved = total == 1 ? ', resolved' : ', all resolved'
      "#{noun}#{resolved if pending.zero?}: #{outcomes.join(', ')}"
    end

    def nits(number) = (count(number, 'optional nit') if number.positive?)

    def older_commit(reviewed, head)
      "Last reviewed commit `#{reviewed[0, 7]}`" if reviewed && head && reviewed != head
    end

    def count(number, noun) = "#{number} #{noun}#{'s' unless number == 1}"

    private_class_method :parts, :pending, :findings, :nits, :older_commit, :count
  end
end
