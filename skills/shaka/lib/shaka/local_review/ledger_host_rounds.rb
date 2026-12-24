# frozen_string_literal: true

require 'digest'
require_relative '../error'
require_relative 'evidence'

module Shaka
  # Rounds from reviewers Shaka did not launch, such as a T3 council. They fill a ledger of their own:
  # `review run` and `review check --ledger` never share one, or either could hide the other's open finding.
  module LocalReviewLedgerHostRounds
    # What `append!` would refuse only after the reviewers ran, checked while their prompts are built.
    # A reached limit is saved, as `review run` saves it, so the comment reports the limit that applied.
    def check_host_start!(base:, head:, max_rounds:)
      return if !host_rounds? || head == last_head

      locked do
        check_limits!(base, head, max_rounds, nil)
        check_round_settled!
      end
    end

    # The number of the round that already holds this exact report, so an interrupted check can be repeated.
    def host_round_number(round)
      digest = Digest::SHA256.file(round.fetch('report')).hexdigest
      index = rounds.index do |kept|
        host_report?(kept) && kept['head'] == round['head'] && kept['report_sha256'] == digest &&
          same_reviewer?(kept, round['reviewer'])
      end
      index && (index + 1)
    end

    private

    def host_rounds?(rounds = self.rounds) = rounds.any? { |round| host_report?(round) }

    def host_report?(round) = round['evidence'] == LocalReviewEvidence::HOST_REPORT

    def check_route!(evidence)
      host = evidence == LocalReviewEvidence::HOST_REPORT
      check_nothing_running! if host
      return if rounds.all? { |round| host_report?(round) == host }

      raise Error, 'This ledger holds reviews Shaka launched; record host reports in a file of their own.' if host

      raise Error, 'This ledger holds reports from reviewers Shaka did not launch; `review run` cannot add to it.'
    end
  end
end
