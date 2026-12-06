# frozen_string_literal: true

require_relative '../publication/managed_region'
require_relative '../publication/intent_verification'

module Shaka
  module PrRecordReport
    # Filters out Markdown blocks whose contents are literal text (fenced code, HTML comments, and <pre>),
    # tracking list-item containers so examples inside list items and indented code stay separated.
    class PlainScanner
      # A backtick fence's info string has no backtick, so a line opening with inline code is not a fence.
      FENCE = /\A {0,3}(`{3,}(?=[^`]*\z)|~{3,})/
      PRE_OPEN = /\A {0,3}<pre(?:[\s>]|\z)/i
      PRE_CLOSE = %r{</pre>}i
      LIST_MARKER = /\A( {0,3}(?:[-+*]|\d{1,9}[.)]))( +|\z)/
      THEMATIC_BREAK = /\A {0,3}(?:(?:- *){3,}|(?:\* *){3,}|(?:_ *){3,})\z/
      NON_PARAGRAPH = %r{\A {0,3}(?:\#{1,6}(?: |\z)|(?:=+|-+) *\z|</?(?:details|summary)(?:[\s>]|\z))}i

      def initialize
        @open = nil
        @indent = 0
        @lists = []
        @paragraph = @empty_list = false
      end

      # Returns [original_line, container_stripped_line, top_level?] for each line outside skipped blocks.
      def scan(lines) = lines.filter_map { |line| process(line) }

      private

      def process(line)
        return blank_line(line) if line.strip.empty?

        text = expand_tabs(line)
        pop_containers(text[/\A */].length)
        return close_block(text) if @open

        open_or_keep(line, text)
      end

      def blank_line(line)
        @lists.pop if @empty_list
        @empty_list = false
        @paragraph = false
        [line, '', @lists.empty?] unless @open
      end

      def pop_containers(indent)
        before = @lists.size
        @lists.pop while @lists.any? && indent < @lists.last
        @paragraph = false if @lists.size < before
        @open = nil if @open && indent < @indent
      end

      def close_block(text)
        @open = nil if closes?(text[@indent..])
        @paragraph = false
        nil
      end

      def open_or_keep(line, text)
        rest = consume_lists(text)
        opener = opening(rest)
        return start_block(opener) if opener

        @paragraph = paragraph_line?(rest)
        [line, rest, @lists.empty?]
      end

      def paragraph_line?(rest)
        return false if @empty_list || (!@paragraph && rest.start_with?('    '))

        !rest.match?(THEMATIC_BREAK) && !rest.match?(NON_PARAGRAPH)
      end

      def start_block(opener)
        @open = opener unless opener == :inline
        @indent = @lists.last || 0 unless opener == :inline
        @paragraph = false
        nil
      end

      def consume_lists(text)
        @empty_list = false
        loop do
          rest = text[(@lists.last || 0)..].to_s
          step, empty = list_advance(rest)
          return rest unless step

          @lists.push((@lists.last || 0) + step)
          @empty_list = empty
          @paragraph = false
        end
      end

      def list_advance(rest)
        return if rest.match?(THEMATIC_BREAK)

        match = rest.match(LIST_MARKER)
        return unless match && list_allowed?(match)

        marker, gap = match.captures
        empty = match.post_match.empty?
        [empty || gap.length > 4 ? marker.length + 1 : marker.length + gap.length, empty]
      end

      def list_allowed?(match) = !@paragraph || (!match.post_match.empty? && !non_one_ordered?(match[1]))

      def non_one_ordered?(marker) = marker.match?(/\d/) && marker[/\d+/].to_i != 1

      def expand_tabs(line)
        return line unless line.include?("\t")

        col = 0
        line.gsub(/[^\t]*\t/) do |chunk|
          col += chunk.length - 1
          pad = 4 - (col % 4)
          col += pad
          "#{chunk.chop}#{' ' * pad}"
        end
      end

      # A fence's delimiter, :comment / :pre for an open HTML block, or :inline for a one-line comment or <pre>.
      def opening(line)
        return line[FENCE, 1] if line.match?(FENCE)
        return line.lstrip[4..].include?('-->') ? :inline : :comment if line.match?(/\A {0,3}<!--/)
        return line.match?(PRE_CLOSE) ? :inline : :pre if line.match?(PRE_OPEN)

        nil
      end

      # Only a run of the opening character at least as long as the opening fence closes it.
      def closes?(line)
        return line.include?('-->') if @open == :comment
        return line.match?(PRE_CLOSE) if @open == :pre

        fence = line[FENCE, 1]
        fence && fence[0] == @open[0] && fence.size >= @open.size && line.strip == fence
      end
    end
    private_constant :PlainScanner

    # Reads the claim a merged pull request left unproven from where the helper published it. Only the helper's
    # own region counts, so a person's text elsewhere in the description cannot add a claim.
    module NotVerified
      UNKNOWN = 'UNKNOWN'
      SECTION = /\A {0,3}##(?:[ \t]|\z)/
      # As in Markdown, closing hashes and surrounding spaces do not change the heading.
      HEADING = /\A {0,3}##[ \t]+Verification(?:[ \t]+#+)?[ \t]*\z/
      LABEL = '**Not verified:** '
      DETAILS_OPEN = /\A<details(?:[\s>]|\z)/i
      DETAILS_END = %r{</details\s*>}i
      IGNORED_INLINE = /(`+).*?\1|<!--.*?-->|\\./
      SUMMARY = %r{<summary(?:\s[^>]*)?>(.*?)</summary\s*>}i
      EVIDENCE = 'Evidence and limitations'

      module_function

      # Whether the description names a claim, reports none, or cannot be read, with the claim's text:
      # each line the helper published under the label, in order, as a reader of the pull request saw them.
      # A proved pull request published no line, or "Nothing." in the earliest layout. UNKNOWN means the
      # description has no helper region or not exactly one Verification heading, as from before descriptions
      # carried one, from a pull request Shaka did not publish, or when the author wrote another such heading;
      # a claim whose text is UNKNOWN stays a claim.
      def read(body)
        # A person who saved the description in GitHub's editor may have left CRLF line endings.
        region = Publishing.managed_region(body.to_s.gsub("\r\n", "\n"))
        published, found = scan(PlainScanner.new.scan(region.to_s.lines.map(&:chomp)))
        return { 'status' => UNKNOWN, 'not_verified' => nil } unless published

        texts = found.map { |line| line.delete_prefix(LABEL).strip }.reject { |text| IntentVerification.proved?(text) }
        return { 'status' => 'proved', 'not_verified' => nil } if texts.empty?

        { 'status' => 'claim', 'not_verified' => texts }
      end

      # The helper writes the line under the Verification heading, or, from late October to early November,
      # directly inside the Evidence and limitations fold, which then followed Verification and any custom
      # sections. A details item nested in that fold is the author's text. In that layout merge limitations
      # were published above the fold under the same label, so a pull request can show two lines.
      def scan(entries)
        folds = []
        sections = []
        found = entries.filter_map do |line, rest, top_level|
          next if fold_marker?(folds, rest.sub(/\A {0,3}/, '').rstrip)

          sections << line if top_section?(folds, top_level, line)
          line if claim_line?(line, folds, sections)
        end
        [entries.one? { |line, _rest, _top| line.match?(HEADING) }, found]
      end

      def top_section?(folds, top_level, line) = folds.empty? && top_level && line.match?(SECTION)

      def claim_line?(line, folds, sections) = line.start_with?(LABEL) && helper_place?(folds, sections)

      def helper_place?(folds, sections)
        (folds.empty? && sections.last&.match?(HEADING)) || (folds == [EVIDENCE] && sections.any?(HEADING))
      end

      # Tracks which folds a line sits in, by each fold's summary; false for a line of content.
      def fold_marker?(folds, text)
        return false if text.start_with?(' ', LABEL)

        clean = text.gsub(IGNORED_INLINE, '')
        return update_folds?(folds, text, clean) if fold_boundary?(folds, text, clean)

        record_summary?(folds, clean)
      end

      def fold_boundary?(folds, text, clean) = text.match?(DETAILS_OPEN) || (!folds.empty? && clean.match?(DETAILS_END))

      def update_folds?(folds, text, clean)
        closes = clean.scan(DETAILS_END).size
        folds.push(closes.zero? ? text[SUMMARY, 1] : nil) if text.match?(DETAILS_OPEN)
        closes.times { folds.pop }
        true
      end

      def record_summary?(folds, clean)
        return false unless !folds.empty? && clean.strip.match?(/\A#{SUMMARY}\z/o)

        folds[-1] ||= clean[SUMMARY, 1]
        true
      end
    end
  end
end
