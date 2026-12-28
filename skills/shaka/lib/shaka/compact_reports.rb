# frozen_string_literal: true

require_relative 'local_review/history'
require_relative 'local_review/published_review'
require_relative 'post_implementation/evidence'
require_relative 'status'

module Shaka
  # Bound long lists without losing their source counts.
  module CompactSamples
    # Preserve literal delimiters in code. Remove comments before splitting report lines.
    COMMENT = /<!--(?:(?!<!--).)*?-->/m
    CODE_OR_COMMENT = /#{RawHtml::InlineScanner::ESCAPE}|(`++).*?(?<!`)\1(?!`)|`++|#{COMMENT}/m
    TAG_LINE = /\A {0,3}(?:#{RawHtml::OPEN_TAG}|#{RawHtml::CLOSE_TAG})\s*\z/
    OPENER = /\A {0,3}(?:>[ \t]*|(?:[-+*]|\d{1,9}[.)])[ \t]+)*<!--/
    VERDICT = /\A\*\*Reviewer verdict:\*\* #{Regexp.union(PostImplementationReport::CONCLUSIONS)}[.,]/
    TABLES = ["| Finding | Status | Reported by |\n| --- | --- | --- |\n", "| Field | Value |\n| --- | --- |\n"].freeze
    CUE = /\A(?:\#\#\ |\*\*(?:Next:|Reviewer\ verdict:|Unresolved\ concerns:|Verification:|Risk:|
           Excluded\ files:|Verdict\ override|Concerns\ recorded)|-\ (?:Next\ check|Weakest\ claim):)/x

    private

    def sample(rows, selected: rows.first(5), &)
      { 'total' => rows.size, 'items' => selected.map(&), 'omitted' => rows.size - selected.size }
    end

    def excerpt(text)
      return unless text.is_a?(String) && !text.strip.empty?

      line = visible_text(text).lines.map(&:strip).reject(&:empty?).join(' ')
      line.size > 240 ? "#{line[0, 240]}…" : line
    end

    def visible_text(text) = without_comments(DescriptionState::VisibleText.call(text.gsub(/\r\n?/, "\n")))

    def without_comments(text)
      return text unless text.include?('<!--') || text.include?('`')

      text = remove_block_comments(text) if text.include?('<!--')
      RawHtml::Chunker.call(text).map do |block|
        parts = block.start_with?(*TABLES) ? block.lines : [block]
        parts.map { |part| strip_comments(part) }
      end.join
    end

    # Keep container comments in their own paragraph. A top-level comment can include blank lines.
    def remove_block_comments(text)
      continued = false
      paragraphs = text.each_line.slice_after do |line|
        continued = true if line.match?(/\A {0,3}<!--/)
        continued = false if line.include?('-->')
        !continued && line.strip.empty?
      end
      paragraphs.map { |lines| strip_html(lines) }.join
    end

    def strip_html(lines)
      return strip_run(lines) if lines.first.match?(TAG_LINE)

      first = lines.index { |line| block_start?(line) }
      return lines.join unless first

      lines.take(first).join + strip_run(lines.drop(first))
    end

    def block_start?(line)
      return false if line.start_with?('    ', "\t")

      line.match?(RawHtml::BLOCK_START) || (line.match?(OPENER) && !line.rstrip.end_with?('-->'))
    end

    # A list or quote can contain HTML without changing how subsequent siblings render code.
    def strip_run(lines)
      first = lines.first
      closed = first.match?(OPENER) && lines.any?(/\A\s*-->\s*\z/)
      return lines.join.gsub(/<!--.*?-->/m, ' ') if closed || first.match?(/\A {0,3}</)

      groups = lines.slice_when do |before, after|
        before.match?(/\A {0,3}>/) ? !after.match?(/\A {0,3}>/) : after.match?(/\A\S/)
      end
      groups.map { |group| strip_container(group) }.join
    end

    def strip_container(group)
      text = group.join
      block_start?(group.first) ? text.gsub(/<!--.*?-->/m, ' ') : text
    end

    def strip_comments(text)
      text.gsub(CODE_OR_COMMENT) { |part| part.start_with?('<!--') ? ' ' : part.tr("\n", ' ') }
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
      result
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
    REPORT_LINE = /^(?:## |\*\*|- )/

    private

    def check_list(rows)
      return unless rows.is_a?(Array)

      cleaned = rows.map { |row| check(row) }
      ordered_checks(cleaned).merge('states' => cleaned.map { it['state'] }.tally)
    end

    def ordered_checks(rows)
      passing, other = rows.partition { |row| RequiredChecks.passing?(row) }
      pending, failed = other.partition { |row| row['bucket'] == 'pending' && row['state'] != Status::WAITING }
      sample(failed + pending + passing, &:itself).merge('passingOrSkipped' => passing.size)
    end

    def check(row)
      return { 'state' => 'UNKNOWN' } unless row.is_a?(Hash) && row['state'].is_a?(String)

      row.slice('name', 'state', 'bucket', 'blocked', 'link')
    end

    def reports(rows)
      posts, rest = partition_reports(rows)
      loops, other = rest.partition { |row| ledger?(row['body']) }
      { 'checkpoints' => checkpoints(posts), 'localReviews' => live_first(loops.map { |row| local_review(row) }),
        'otherComments' => sample(other) { |row| row.slice('author', 'url') } }
    end

    def partition_reports(rows)
      normalized = rows.reverse.map { |row| row.merge('body' => row['body'].to_s.gsub("\r\n", "\n")) }
      # Count even a truncated newer reply here. Only the evidence reader can recognize its contents.
      normalized.partition { |row| row['body'].start_with?('<!-- shaka:reply:post-implementation-') }
    end

    def ledger?(body)
      body.match?(PublishedReview::LEDGER) && body.lines[1..3].none? { it.start_with?(LocalReviewHistory::MARKER) }
    end

    def source(row, head)
      row.slice('url', 'author', 'created_at').merge('head' => head, 'matchesHead' => head && head == @head)
    end

    def live_first(reports)
      live, rest = reports.partition { |row| row['matchesHead'] }
      sample(live + rest, &:itself)
    end

    def checkpoints(posts)
      ordered = posts.sort_by { |row| CommentHistory.order(row) }.reverse
      newest = ordered.uniq { |row| row['author'].to_s.downcase }
      reports = newest.map { |row| checkpoint(row) }
      live_first(reports).merge(live_claims(reports), 'earlierPosts' => posts.size - newest.size)
    end

    def live_claims(reports)
      live = reports.select { it['matchesHead'] }
      { 'liveHeadStates' => live.map { it['state'] }.uniq,
        'liveHeadRecommendations' => live.filter_map { it['recommendation'] }.uniq }
    end

    # Use the checkpoint reader on each author's newest admitted post. Never fall back past a broken one.
    def checkpoint(row)
      post = row.merge('user' => { 'login' => row['author'] }, 'html_url' => row['url'])
      evidence = PostImplementationEvidence.new(Screened.new([post]), accounts: [row['author']])
      attested = evidence.attested
      head = attested&.fetch('head')
      return source(row, nil) unless head

      source(row, head).merge(verdict(evidence, head), 'state' => attested['state'],
                                                       'excerpts' => checkpoint_lines(row['body']))
    end

    def verdict(evidence, head)
      { 'recommendation' => evidence.recommendation(head), 'verification' => evidence.adequacy(head),
        'reviewerRisk' => evidence.published_risk(head)&.fetch('rating') }
    end

    def checkpoint_lines(body)
      # Only standalone tags delimit published folds. Inline examples can name either tag.
      visible = visible_text(body)
      visible.gsub!(%r{^<details>\n(?:(?!</?details>$).*\n)*</details>$}, "\n")
      # Keep the order and continuation lines. A heading inside a finding is not a reliable section boundary.
      blocks = visible.lines.drop_while { |line| !line.match?(REPORT_LINE) }.slice_before(REPORT_LINE)
      checkpoint_sample(blocks.map(&:join))
    end

    def local_review(row)
      body = row['body']
      head = ReviewAttestation.read_identified(body)&.head
      header = header_head(body)
      facts = source(row, head).merge('headerHead' => header)
      facts['matchesHead'] = nil if head != header
      facts.merge(attention(body),
                  'outcome' => excerpt(body[LocalReviewEvidence::OUTCOME, 1]),
                  'findings' => LocalReviewTally.read(body)&.fetch('findings'))
    end

    def header_head(body)
      marker = body[LocalReviewEvidence::OUTCOME].to_s[/^<!-- shaka:local-reviewers (.*) -->$/, 1]
      data = JSON.parse(marker || 'null')
      data['head'].to_s[LocalReviewEvidence::SHA] if data.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    def findings(rows)
      other, unassessed = rows.partition { |line| line.split(' | ', 3)[1] != 'Unassessed' }
      sample(other + unassessed) { |line| line.split(' | ', 3).map { |cell| excerpt(cell) }.join(' | ') }
    end

    def attention(body)
      body = visible_text(body.partition("\n<details>").first)
      notices = body.lines.grep(/^(?:## |\*\*)/).grep_v(/^\*\*(?:Reviewed revision|Outcome|Reviewed commits):/)
      table = body.split("| Finding | Status | Reported by |\n", 2)[1]
      rows = table.lines.drop(1).take_while { |line| line.start_with?('|') } if table
      { 'notices' => notice_sample(notices), 'attention' => rows && findings(rows) }
    end
  end
end
