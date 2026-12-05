# frozen_string_literal: true

require_relative '../publication/managed_region'
require_relative '../publication/intent_verification'

module Shaka
  module PrRecordReport
    # Reads the claim a merged pull request left unproven from the Verification section the helper published.
    # Only the helper's own region counts, so a person's text elsewhere in the description cannot add a claim.
    module NotVerified
      UNKNOWN = 'UNKNOWN'
      INTENT = '## Intent'
      HEADING = '## Verification'
      LABEL = '**Not verified:** '
      FENCE = /\A {0,3}(`{3,}|~{3,})/

      module_function

      # Whether the description names a claim, proved every claim, or cannot be read, with the claim's text.
      # A proved pull request published no line, or "Nothing." in the earliest layout. UNKNOWN means the
      # description has no helper region or no Verification section, as from before descriptions carried
      # one or from a pull request Shaka did not publish; a claim whose text is UNKNOWN stays a claim.
      def read(body)
        section = verification(Publishing.managed_region(body))
        return { 'status' => UNKNOWN, 'not_verified' => nil } unless section

        text = claim(section)
        text ? { 'status' => 'claim', 'not_verified' => text } : { 'status' => 'proved', 'not_verified' => nil }
      end

      def claim(section)
        text = section.find { |line| line.start_with?(LABEL) }&.delete_prefix(LABEL)&.strip
        text unless text.nil? || IntentVerification.proved?(text)
      end

      # The section's lines, from its heading to the next heading of the same level. The helper writes it
      # right after Intent, whose fields are single lines, so a heading quoted in the summary above is skipped,
      # as is any line inside a fenced code block.
      def verification(region)
        lines = unfenced(region.to_s.lines.map(&:chomp))
        intent = lines.index(INTENT)
        start = intent && lines.each_index.find { |index| index > intent && lines[index] == HEADING }
        return unless start

        lines[(start + 1)..].take_while { |line| !line.start_with?('## ') }
      end

      # As in Markdown, only a run of the opening character at least as long as the opening fence closes it.
      def unfenced(lines)
        opening = nil
        lines.reject do |line|
          fence = line[FENCE, 1]
          next (opening = fence) if opening.nil?

          opening = nil if closes?(opening, fence, line)
          true
        end
      end

      def closes?(opening, fence, line)
        fence && fence[0] == opening[0] && fence.size >= opening.size && line.strip == fence
      end
    end
  end
end
