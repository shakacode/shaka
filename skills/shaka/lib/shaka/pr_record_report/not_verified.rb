# frozen_string_literal: true

require_relative '../publication/managed_region'
require_relative '../publication/intent_verification'

module Shaka
  module PrRecordReport
    # Reads the claim a merged pull request left unproven from where the helper published it. Only the helper's
    # own region counts, so a person's text elsewhere in the description cannot add a claim.
    module NotVerified
      UNKNOWN = 'UNKNOWN'
      HEADING = '## Verification'
      LABEL = '**Not verified:** '
      FENCE = /\A {0,3}(`{3,}|~{3,})/
      SUMMARY = %r{\A<summary>(.*)</summary>\z}
      EVIDENCE = 'Evidence and limitations'

      module_function

      # Whether the description names a claim, proved every claim, or cannot be read, with the claim's text:
      # every line the helper published under the label, as a reader of the pull request saw them.
      # A proved pull request published no line, or "Nothing." in the earliest layout. UNKNOWN means the
      # description has no helper region or not exactly one Verification heading, as from before descriptions
      # carried one, from a pull request Shaka did not publish, or when the author wrote another such heading;
      # a claim whose text is UNKNOWN stays a claim.
      def read(body)
        published, found = scan(plain(Publishing.managed_region(body).to_s.lines.map(&:chomp)))
        return { 'status' => UNKNOWN, 'not_verified' => nil } unless published

        texts = found.map { |line| line.delete_prefix(LABEL).strip }.reject { |text| IntentVerification.proved?(text) }
        return { 'status' => 'proved', 'not_verified' => nil } if texts.empty?

        { 'status' => 'claim', 'not_verified' => texts.join(' ') }
      end

      # The helper writes the line under the Verification heading, or, from late October to early November,
      # directly inside the Evidence and limitations fold, which then followed any custom sections. A details
      # item nested in that fold is the author's text. In that layout merge limitations were published above
      # the fold under the same label, so a pull request can show two lines.
      def scan(lines)
        folds = []
        section = nil
        found = lines.select do |line|
          next false if fold_marker?(folds, line.strip)

          section = line if folds.empty? && line.start_with?('## ')
          line.start_with?(LABEL) && helper_place?(folds, section)
        end
        [lines.count(HEADING) == 1, found]
      end

      def helper_place?(folds, section) = (folds.empty? && section == HEADING) || folds == [EVIDENCE]

      # Tracks which folds a line sits in, by each fold's summary; false for a line of content.
      def fold_marker?(folds, text)
        if text == '<details>' then folds.push(nil)
        elsif text == '</details>' then folds.pop
        elsif text.match?(SUMMARY) && !folds.empty? then folds[-1] ||= text[SUMMARY, 1]
        else return false
        end
        true
      end

      # The lines a reader sees as Markdown structure: fenced code and HTML comments are left out. As in
      # Markdown, only a run of the opening character at least as long as the opening fence closes it.
      def plain(lines) = uncommented(unfenced(lines))

      def unfenced(lines)
        opening = nil
        lines.reject do |line|
          next (opening = line[FENCE, 1]) if opening.nil?

          opening = nil if closes?(opening, line)
          true
        end
      end

      def uncommented(lines)
        comment = false
        lines.reject do |line|
          next (comment = opens_comment?(line)) unless comment

          comment = !line.include?('-->')
          true
        end
      end

      def closes?(opening, line)
        fence = line[FENCE, 1]
        fence && fence[0] == opening[0] && fence.size >= opening.size && line.strip == fence
      end

      # As in Markdown, a comment block starts its line; "<!--" inside a sentence, as in a code span, is text.
      def opens_comment?(line) = line.match?(/\A {0,3}<!--/) && !line.lstrip[4..].include?('-->')
    end
  end
end
