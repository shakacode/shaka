# frozen_string_literal: true

require_relative '../error'
require_relative 'evidence'

module Shaka
  # Rounds from reviewers Shaka did not launch, such as a T3 council. They fill a ledger of their own:
  # `review run` and `review check --ledger` never share one, or either could hide the other's open finding.
  module LocalReviewLedgerHostRounds
    # What `append!` would refuse only after the reviewer ran, checked while its prompt is built. The prompt
    # knows no settings digest, so it takes the last round's. A reached limit is saved, as `review run` saves
    # it, so the comment reports the limit that applied.
    def check_host_start!(base:, head:, reviewer:, max_rounds:)
      locked do
        check_route!(LocalReviewEvidence::HOST_REPORT)
        self.settings = rounds.last&.fetch('settings', nil)
        check_next!(base:, head:, reviewer:, max_rounds:)
      end
    end

    # Appends a checked host report. A refused one leaves the file as it was, even at a lowered limit.
    def append_host!(**, &)
      @keep_limit = true
      append!(**, &)
    ensure
      @keep_limit = false
    end

    private

    def host_rounds?(rounds = self.rounds) = rounds.any? { |round| host_report?(round) }

    def host_report?(round) = round['evidence'] == LocalReviewEvidence::HOST_REPORT

    def check_route!(evidence)
      if evidence == LocalReviewEvidence::HOST_REPORT
        check_nothing_running!
        raise Error, '`review run` started this ledger; record host reports in a file of their own.' if launched?
      elsif host_rounds?
        raise Error, 'This ledger holds reports from reviewers Shaka did not launch; `review run` cannot add to it.'
      end
    end

    # A start that failed saves no round, only the id and any budget it spent.
    def launched? = rounds.empty? ? data.key?('id') : !rounds.all? { |round| host_report?(round) }
  end
end
