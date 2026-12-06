# frozen_string_literal: true

require_relative '../publication/managed_region'
require_relative '../publication/intent_verification'

module Shaka
  module PrRecordReport
    # Reads the claim a merged pull request left unproven from where the helper published it. Only the helper's
    # own region counts, so a person's text elsewhere in the description cannot add a claim.
    module NotVerified
      UNKNOWN = 'UNKNOWN'
      SECTION = /\A {0,3}##(?:[ \t]|\z)/
      # As in Markdown, closing hashes and surrounding spaces do not change the heading.
      HEADING = /\A {0,3}##[ \t]+Verification(?:[ \t]+#+)?[ \t]*\z/
      LABEL = '**Not verified:** '
      # A backtick fence's info string has no backtick, so a line opening with inline code is not a fence.
      FENCE = /\A {0,3}(`{3,}(?=[^`]*\z)|~{3,})/
      PRE_OPEN = /\A {0,3}<pre(?:[\s>]|\z)/i
      PRE_CLOSE = %r{</pre>}i
      LIST_MARKER = /\A( {0,3}(?:[-+*]|\d{1,9}[.)]))( +|\z)/
      THEMATIC_BREAK = /\A {0,3}(?:(?:- *){3,}|(?:\* *){3,})\z/
      DETAILS_OPEN = /\A<details(?:[\s>]|\z)/i
      DETAILS_END = %r{</details\s*>}i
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
        published, found = scan(plain(region.to_s.lines.map(&:chomp)))
        return { 'status' => UNKNOWN, 'not_verified' => nil } unless published

        texts = found.map { |line| line.delete_prefix(LABEL).strip }.reject { |text| IntentVerification.proved?(text) }
        return { 'status' => 'proved', 'not_verified' => nil } if texts.empty?

        { 'status' => 'claim', 'not_verified' => texts }
      end

      # The helper writes the line under the Verification heading, or, from late October to early November,
      # directly inside the Evidence and limitations fold, which then followed Verification and any custom
      # sections. A details item nested in that fold is the author's text. In that layout merge limitations
      # were published above the fold under the same label, so a pull request can show two lines.
      def scan(lines)
        folds = []
        sections = []
        found = lines.select do |line|
          next false if fold_marker?(folds, line.strip)

          sections << line if folds.empty? && line.match?(SECTION)
          line.start_with?(LABEL) && helper_place?(folds, sections)
        end
        [lines.grep(HEADING).one?, found]
      end

      def helper_place?(folds, sections)
        (folds.empty? && sections.last&.match?(HEADING)) || (folds == [EVIDENCE] && sections.any?(HEADING))
      end

      # Tracks which folds a line sits in, by each fold's summary; false for a line of content.
      def fold_marker?(folds, text)
        if text.match?(DETAILS_OPEN) then folds.push(text[SUMMARY, 1]) unless text.match?(DETAILS_END)
        elsif text.match?(/\A#{DETAILS_END}\z/o) then folds.pop
        elsif text.match?(/\A#{SUMMARY}\z/o) && !folds.empty? then folds[-1] ||= text[SUMMARY, 1]
        else return false
        end
        true
      end

      # The lines a reader sees as Markdown structure: fenced code, HTML comments, and <pre> blocks are left
      # out, including blocks inside list items; whichever opens first holds until it closes.
      def plain(lines)
        state = { open: nil, indent: 0, lists: [] }
        lines.reject { |line| skip_line?(line, state) }
      end

      def skip_line?(line, state)
        return !state[:open].nil? if line.strip.empty?

        text = expand_tabs(line)
        pop_containers(state, text[/\A */].length)
        return open_block?(state, text) unless state[:open]

        state[:open] = nil if closes?(state[:open], text[state[:indent]..])
        true
      end

      def pop_containers(state, indent)
        state[:lists].pop while state[:lists].any? && indent < state[:lists].last
        state[:open] = nil if state[:open] && indent < state[:indent]
      end

      def open_block?(state, text)
        rest = consume_lists(text, state[:lists])
        return false unless (opener = opening(rest))

        state[:open] = opener
        state[:indent] = state[:lists].last || 0
        true
      end

      def consume_lists(text, lists)
        loop do
          rest = text[(lists.last || 0)..].to_s
          step = list_advance(rest)
          return rest unless step

          lists.push((lists.last || 0) + step)
        end
      end

      def list_advance(rest)
        return if rest.match?(THEMATIC_BREAK) || !(match = rest.match(LIST_MARKER))

        marker, gap = match.captures
        match.post_match.empty? || gap.length > 4 ? marker.length + 1 : marker.length + gap.length
      end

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

      # A fence's delimiter, or :comment / :pre for an HTML block left open on its line. As in Markdown,
      # these blocks start their line, so "<!--" or "<pre>" inside a sentence is text.
      def opening(line)
        line[FENCE, 1] ||
          (:comment if line.match?(/\A {0,3}<!--/) && !line.lstrip[4..].include?('-->')) ||
          (:pre if line.match?(PRE_OPEN) && !line.match?(PRE_CLOSE))
      end

      # Only a run of the opening character at least as long as the opening fence closes it.
      def closes?(open, line)
        return line.include?('-->') if open == :comment
        return line.match?(PRE_CLOSE) if open == :pre

        fence = line[FENCE, 1]
        fence && fence[0] == open[0] && fence.size >= open.size && line.strip == fence
      end
    end
  end
end
