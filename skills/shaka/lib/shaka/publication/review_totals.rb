# frozen_string_literal: true

module Shaka
  # Says how much review the change got and what became of the findings, linked to the review comment. The pull's
  # shaka_review holds the totals the description command read from that comment; without them only the link shows.
  module ReviewTotals
    LABEL = '**Linked code review:**'
    COMMENT_URL = %r{\Ahttps://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/\d+#issuecomment-\d+\z}

    module_function

    # The links line refuses a malformed review URL, so this leaves one out.
    def render(content, pull)
      url = content['review'].to_s.strip
      lines = []
      lines << review_line(url, pull) if url.match?(COMMENT_URL)
      note = content.dig('verification', 'council') if content['verification'].is_a?(Hash)
      lines << "**Council:** #{PublicationText.single_line(note, 'verification council')}" if note
      lines
    end

    def review_line(url, pull)
      totals = pull&.dig('shaka_review')
      return "#{LABEL} [review comment](#{url})" unless totals

      "#{LABEL} #{parts(totals, url, pull.dig('head', 'sha')).join('. ')}."
    end

    def parts(totals, url, head)
      [pending(totals['pending']), ('**Earlier reviews flagged open findings**' if totals['earlier_pending']),
       ('Incomplete review history' if totals['incomplete']), *summary(totals, url),
       council(totals), older_commit(totals['head'], head)].compact
    end

    def round_label(totals)
      rounds = totals['rounds'] || totals['commits']
      rounds.positive? ? count(rounds, 'round') : 'review comment'
    end

    def summary(totals, url)
      label = round_label(totals)
      return ["[#{label}](#{url})"] unless totals['commits']

      reviewers = count(totals['reviewers'], 'reviewer')
      result = [findings(totals['findings'], totals['pending']), nits(totals['nits'])].compact
      cost = totals['cost']&.gsub('<', '&lt;')
      return [*result, "[#{label} · #{reviewers}](#{url})", cost] unless totals['previous']

      ["[#{label}](#{url})", "Latest review: #{reviewers}", *result, cost]
    end

    def council(totals)
      return 'Council review included' if totals['council']

      'Earlier Council review' if totals['earlier_council']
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

    def nits(number) = (count(number, 'nit') if number.positive?)

    def older_commit(reviewed, head)
      "Last reviewed commit `#{reviewed[0, 7]}`" if reviewed && head && reviewed != head
    end

    def count(number, noun) = "#{number} #{noun}#{'s' unless number == 1}"

    private_class_method :review_line, :summary, :council, :parts, :pending, :findings, :nits, :older_commit,
                         :round_label, :count
  end
end
