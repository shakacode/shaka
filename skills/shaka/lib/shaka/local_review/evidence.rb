# frozen_string_literal: true

require_relative '../review_attestation'

module Shaka
  # Shared commit and reviewer attestation checks for both evidence paths.
  module LocalReviewEvidence
    SHA = /\A[0-9a-f]{40}\z/
    # The evidence `review check` reports for a review Shaka did not launch.
    HOST_REPORT = 'host_report'
    # Opens such a round's coverage wherever a published comment shows it.
    HOST_LABEL = 'reported to Shaka, which did not launch this reviewer; '

    # A main review comment's header down to its Outcome line. Anchored at the start so no report,
    # and no continuation comment of earlier reports, can write or restate that line.
    OUTCOME = Regexp.new('\A(?:<!-- shaka:reply:[^\n]* -->\n)?# Local Adversarial Review\n\n' \
                         "#{ReviewAttestation::MARKER}\\n\\n" \
                         '\*\*Reviewed revision:\*\* [^\n]*\n\n\*\*Outcome:\*\* ([^\n]*)$').freeze

    # How many findings a published review says need attention, or nil when body is not a main review comment.
    def self.pending_count(body)
      # GitHub's web editor stores CRLF, and the attestation that goes with this line tolerates it.
      outcome = body.gsub("\r\n", "\n")[OUTCOME, 1]
      outcome && outcome[/\A(\d+) findings? needs? attention/, 1].to_i
    end

    # A misspelled value would pass a host report off as a launched review, so it is refused.
    def self.host_report?(value, number)
      return !value.nil? if [nil, HOST_REPORT].include?(value)

      raise Error, "Round #{number} evidence must be #{HOST_REPORT}, as `review check` returns it, or left out " \
                   'for a `review run` round.'
    end

    # What a round covered, opening with the host label so no agent has to remember to write it.
    def self.coverage(round, missing: 'UNKNOWN; see evidence.')
      "#{HOST_LABEL if round.host_report?}#{round.value('coverage') || missing}"
    end

    def self.valid?(text, head:, reviewer:, effort: nil) = ReviewAttestation.closes?(text, head:, reviewer:, effort:)
  end
end
