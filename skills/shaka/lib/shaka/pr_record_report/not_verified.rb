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

      module_function

      # The claim's text; nil when the pull request proved every claim, so the helper published no line or the
      # earliest layout's "Nothing."; UNKNOWN when the description has no helper region or no Verification
      # section, as from before descriptions carried one or from a pull request Shaka did not publish.
      def read(body)
        section = verification(Publishing.managed_region(body))
        return UNKNOWN unless section

        line = section.find { |text| text.start_with?(LABEL) }
        text = line&.delete_prefix(LABEL)&.strip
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

      def unfenced(lines)
        fenced = false
        lines.reject do |line|
          fence = line.match?(/\A\s{0,3}(```|~~~)/)
          fenced = !fenced if fence
          fence || fenced
        end
      end
    end
  end
end
