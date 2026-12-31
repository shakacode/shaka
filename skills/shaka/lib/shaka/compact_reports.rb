# frozen_string_literal: true

require_relative 'local_review/evidence'
require_relative 'local_review/history'
require_relative 'local_review/tally'
require_relative 'post_implementation/evidence'
require_relative 'status'

module Shaka
  # Bound long lists without losing their source counts.
  module CompactSamples
    CODE = /#{RawHtml::InlineScanner::ESCAPE}|(`++).*?(?<!`)\1(?!`)|`++/m
    VERDICT = /\A\*\*Reviewer verdict:\*\* #{Regexp.union(PostImplementationReport::CONCLUSIONS)}[.,]/
    TABLES = ["| Finding | Status | Reported by |\n| --- | --- | --- |\n", "| Field | Value |\n| --- | --- |\n"].freeze
    CUE = /\A(?:\#\#\ |\*\*(?:Next:|Reviewer\ verdict:|Unresolved\ concerns:|Verification:|Risk:|
           Excluded\ files:|Verdict\ override|Concerns\ recorded)|-\ (?:Next\ check|Weakest\ claim):)/x

    private

    def sample(rows, selected: rows.first(5), &)
      { 'total' => rows.size, 'items' => selected.map(&), 'omitted' => rows.size - selected.size }
    end

    def live_first(reports)
      live, rest = reports.partition { it['matchesHead'] }
      sample(live + rest, &:itself)
    end

    def ordered_decisions(decisions)
      live, older = decisions.partition { it['commit_id'] == @head }
      ordered = live + older
      ordered.uniq { it['state'] } | ordered
    end

    def representatives(rows, key) = rows.select { it[key] }.uniq { it[key] }

    def sample_checkpoints(reports)
      live, rest = reports.partition { it['matchesHead'] }
      recommendations = representatives(live, 'recommendation')
      # A report with a recommendation can represent its state in the same slot.
      states = representatives(recommendations | live, 'state')
      result = sample((states | recommendations | live) + rest, &:itself)
      link_claims(result, live)
      result.merge('liveHeadStates' => states.map { it['state'] },
                   'liveHeadRecommendations' => recommendations.map { it['recommendation'] })
    end

    def link_claims(result, live)
      return if live.size <= result['items'].size

      result['liveHeadSources'] = %w[recommendation reviewerRisk verification highRiskNoticeMention].to_h do |key|
        [key, live.uniq { it[key] }.to_h { |row| [row[key] || 'missing', row['url']] }]
      end
    end

    def ordered_checks(rows)
      passing, other = rows.partition { |row| RequiredChecks.passing?(row) }
      failed, remaining = other.partition { |row| row['bucket'] == 'fail' }
      pending, blocked = remaining.partition { |row| pending_check?(row) }
      sample(failed + blocked + pending + passing, &:itself).merge('passingOrSkipped' => passing.size)
    end

    def pending_check?(row) = row['bucket'] == 'pending' && row['state'] != Status::WAITING

    def excerpt(text)
      return unless text.is_a?(String) && !text.strip.empty?

      line = text.lines.map(&:strip).reject(&:empty?).join(' ')
      line.size > 240 ? "#{line[0, 240]}…" : line
    end

    # The existing reader removes fenced examples and standalone multiline comments.
    # Don't guess where a remaining delimiter ends, even if it looks like a code example.
    def prose(text, visible: nil, url: nil)
      raw = text.to_s.gsub(/\r\n?/, "\n")
      # If the reader drops a final marker line, an open block could hide the rest of the report.
      visible ||= DescriptionState::VisibleText.call("#{raw}\n.").delete_suffix!("\n.")
      visible = visible&.gsub(/^.+$/) { |line| marker_line?(line) ? '' : line }
      return { 'ambiguousExcerpts' => true, 'url' => url }.compact if !visible || ambiguous_comments?(raw, visible)

      yield flatten_code(visible)
    end

    def marker_line?(line)
      return false unless line.start_with?('<!-- ') && line.end_with?(' -->') && line.size >= 9

      content = line[5...-4]
      !content.include?('<!--') && !content.include?('-->')
    end

    def ambiguous_comments?(raw, visible)
      raw.scan('<!--').size != raw.scan('-->').size || raw.match?(/-->.*\S/) ||
        visible.include?('<!--') || visible.include?('-->')
    end

    def flatten_code(text)
      return text unless text.include?('`')

      RawHtml::Chunker.call(text).map do |block|
        parts = block.start_with?(*TABLES) ? block.lines : [block]
        parts.map { |part| part.gsub(CODE) { |span| span.tr("\n", ' ') } }
      end.join
    end

    # Prefer the action before the verdict and the concerns that follow it.
    def verdict_context(lines, index)
      action = lines.take(index).rindex { it.start_with?('**Next:**') }
      heading = (index...lines.size).find { |i| lines[i].start_with?('**Unresolved concerns:**') }
      context = [action, index].compact
      context.push(heading, heading + 1) if heading && lines[heading + 1]
      context
    end

    # A recap or accepted finding can quote a verdict. Sample both ends without choosing a winner.
    def checkpoint_order(lines, anchors)
      indices = lines.each_index.to_a
      focus = anchors.flat_map { |i| verdict_context(lines, i) }
      labels = indices.select { |i| lines[i].match?(CUE) }
      indices.first(1) | focus | labels.last(7) | indices.rotate(anchors.first || 0)
    end

    def checkpoint_sample(lines)
      verdicts = lines.each_index.select { |i| lines[i].match?(VERDICT) }
      result = excerpts(lines, checkpoint_order(lines, verdicts.last(1) | verdicts.first(1)), 16)
      result['ambiguousVerdict'] = true if verdicts.size > 1
      result['ambiguousConcerns'] = true if lines.count { it.start_with?('**Unresolved concerns:**') } > 1
      result
    end

    def findings(rows)
      other, unassessed = rows.partition { |line| line.split(' | ', 3)[1] != 'Unassessed' }
      sample(other + unassessed) { |line| line.split(' | ', 3).map { |cell| excerpt(cell) }.join(' | ') }
    end

    def notice_sample(lines)
      repeated, other = lines.each_index.partition { |i| lines[i].start_with?('**Assessment reference unavailable:') }
      excerpts(lines, other + repeated, 10)
    end

    def excerpts(lines, indices, limit)
      sample(lines, selected: indices.first(limit).sort) { |i| excerpt(lines[i]) }
    end
  end

  # Project only screened comments. Keep each claim with its source, even when reports disagree.
  module CompactReports
    include CompactSamples

    Screened = Data.define(:issue_comments)
    HEADER_MARKER = /^#{ReviewAttestation::MARKER}$/
    REPORT_LINE = /^(?:## |\*\*|- )/

    private

    def check_list(rows)
      return unless rows.is_a?(Array)

      cleaned = rows.map { |row| check(row) }
      ordered_checks(cleaned).merge('states' => cleaned.map { it['state'] }.tally)
    end

    def check(row)
      return { 'state' => 'UNKNOWN' } unless row.is_a?(Hash) && row['state'].is_a?(String)

      row.slice('name', 'state', 'bucket', 'blocked', 'link')
    end

    def reports(rows)
      posts, rest = partition_reports(rows)
      loops, other = rest.partition { |row| ledger?(row['body']) }
      { 'checkpoints' => checkpoints(posts), 'localReviews' => local_reviews(loops),
        'otherComments' => sample(other) { |row| row.slice('author', 'url') } }
    end

    def partition_reports(rows)
      normalized = rows.reverse.map { |row| row.merge('body' => row['body'].to_s.gsub("\r\n", "\n")) }
      # Count even a truncated newer reply here. Only the evidence reader can recognize its contents.
      normalized.partition { |row| PostImplementationHistory::KEY.match?("#{row['body']}\n") }
    end

    def ledger?(body)
      return true if body.match?(LocalReviewEvidence::OUTCOME)

      body.match?(LocalReviewHistory::KEY) && body.lines[1..3].none? { it.start_with?(LocalReviewHistory::MARKER) }
    end

    # Republishing edits a comment in place. Listing order cannot identify the operative review.
    def local_reviews(rows)
      pending, rest = rows.map { local_review(it) }.partition { it['pending'].to_i.positive? }
      live_first(pending + rest).merge('reportsWithPending' => pending.size)
    end

    def source(row, head)
      row.slice('url', 'author', 'created_at').merge('head' => head, 'matchesHead' => head && head == @head)
    end

    def checkpoints(posts)
      ordered = posts.sort_by { |row| CommentHistory.order(row) }.reverse
      newest = ordered.uniq { |row| row['author'].to_s.downcase }
      reports = newest.map { |row| checkpoint(row) }
      sample_checkpoints(reports).merge('earlierPosts' => posts.size - newest.size)
    end

    # Use the checkpoint reader on each author's newest admitted post. Never fall back past a broken one.
    def checkpoint_evidence(row)
      post = row.merge('user' => { 'login' => row['author'] }, 'html_url' => row['url'])
      PostImplementationEvidence.new(Screened.new([post]), accounts: [row['author']])
    end

    def checkpoint(row)
      evidence = checkpoint_evidence(row)
      attested = evidence.attested
      head = attested&.fetch('head')
      return source(row, nil) unless head

      quotes = prose(row['body']) { |text| checkpoint_quotes(text) }
      quotes['highRiskNoticeMention'] = 'ambiguous' if quotes['ambiguousExcerpts']
      source(row, head).merge(verdict(evidence, head), quotes, 'state' => attested['state'])
    end

    def verdict(evidence, head)
      { 'recommendation' => evidence.recommendation(head), 'verification' => evidence.adequacy(head),
        'reviewerRisk' => evidence.published_risk(head)&.fetch('rating') }
    end

    def checkpoint_quotes(text)
      # Only standalone tags delimit published folds. Inline examples can name either tag.
      visible = text.gsub(%r{^<details>\n(?:(?!</?details>$).*\n)*</details>$}, "\n")
      # Keep the order and continuation lines. A heading inside a finding is not a reliable section boundary.
      blocks = visible.lines.drop_while { |line| !line.match?(REPORT_LINE) }.slice_before(REPORT_LINE)
      { 'excerpts' => checkpoint_sample(blocks.map(&:join)),
        'highRiskNoticeMention' => visible[PostImplementationRisk::UNREAD_FILES] }.compact
    end

    # The gate reader also returns zero for unknown outcome text. Only expose an explicit zero.
    def pending_count(body)
      count = LocalReviewEvidence.pending_count(body)
      return count if count&.positive?

      0 if body[LocalReviewEvidence::OUTCOME, 1] == 'No open findings; closed and optional findings are in history.'
    end

    def local_review(row)
      body = row['body']
      head = ReviewAttestation.read_identified(body)&.head
      header = header_head(body)
      facts = source(row, head).merge('headerHead' => header)
      facts['matchesHead'] = nil if head != header
      facts.merge(review_prose(body), 'pending' => pending_count(body),
                                      'findings' => LocalReviewTally.read(body)&.fetch('findings'))
    end

    def review_prose(body)
      prose(body.partition("\n<details>").first) do |text|
        attention(text).merge('outcome' => excerpt(body[LocalReviewEvidence::OUTCOME, 1]))
      end
    end

    def header_head(body)
      marker = body[LocalReviewEvidence::OUTCOME].to_s[HEADER_MARKER]
      return unless marker

      data = JSON.parse(marker.split(/ /, 3).last.delete_suffix(' -->'))
      data['head'].to_s[LocalReviewEvidence::SHA] if data.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    def attention(body)
      notices = body.lines.grep(/^(?:## |\*\*)/).grep_v(/^\*\*(?:Reviewed revision|Outcome|Reviewed commits):/)
      table = body.split("| Finding | Status | Reported by |\n", 2)[1]
      rows = table.lines.drop(1).take_while { |line| line.start_with?('|') } if table
      { 'notices' => notice_sample(notices), 'attention' => rows && findings(rows) }
    end
  end
end
