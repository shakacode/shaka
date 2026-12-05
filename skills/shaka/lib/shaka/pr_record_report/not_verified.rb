# frozen_string_literal: true

require_relative '../publication/managed_region'
require_relative '../publication/intent_verification'

module Shaka
  module PrRecordReport
    # Reads the claim a merged pull request left unproven from where the helper published it. Only the helper's
    # own region counts, so a person's text elsewhere in the description cannot add a claim.
    module NotVerified
      UNKNOWN = 'UNKNOWN'
      # As in Markdown, closing hashes and surrounding spaces do not change the heading.
      HEADING = /\A {0,3}##[ \t]+Verification(?:[ \t]+#+)?[ \t]*\z/
      LABEL = '**Not verified:** '
      # A backtick fence's info string has no backtick, so a line opening with inline code is not a fence.
      FENCE = /\A {0,3}(`{3,}(?=[^`]*\z)|~{3,})/
      SUMMARY = %r{\A<summary>(.*)</summary>\z}
      EVIDENCE = 'Evidence and limitations'

      module_function

      # Whether the description names a claim, proved every claim, or cannot be read, with the claim's text:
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

          sections << line if folds.empty? && line.start_with?('## ')
          line.start_with?(LABEL) && helper_place?(folds, sections)
        end
        [lines.grep(HEADING).one?, found]
      end

      def helper_place?(folds, sections)
        (folds.empty? && sections.last&.match?(HEADING)) || (folds == [EVIDENCE] && sections.any?(HEADING))
      end

      # Tracks which folds a line sits in, by each fold's summary; false for a line of content.
      def fold_marker?(folds, text)
        if text == '<details>' then folds.push(nil)
        elsif text == '</details>' then folds.pop
        elsif text.match?(SUMMARY) && !folds.empty? then folds[-1] ||= text[SUMMARY, 1]
        else return false
        end
        true
      end

      # The lines a reader sees as Markdown structure: fenced code and HTML comments are left out, and
      # whichever opens first holds until it closes, so a fence inside a comment changes nothing.
      def plain(lines)
        open = nil
        lines.reject do |line|
          next (open = opening(line)) if open.nil?

          open = nil if closes?(open, line)
          true
        end
      end

      # A fence's delimiter, or :comment for a comment block left open on its line. As in Markdown, a comment
      # block starts its line, so "<!--" inside a sentence, as in a code span, is text.
      def opening(line)
        line[FENCE, 1] || (:comment if line.match?(/\A {0,3}<!--/) && !line.lstrip[4..].include?('-->'))
      end

      # Only a run of the opening character at least as long as the opening fence closes it.
      def closes?(open, line)
        return line.include?('-->') if open == :comment

        fence = line[FENCE, 1]
        fence && fence[0] == open[0] && fence.size >= open.size && line.strip == fence
      end
    end
  end
end
