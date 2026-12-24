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
      locked do
        check_route!(LocalReviewEvidence::HOST_REPORT)
        next if head == last_head

        check_limits!(base, head, max_rounds, nil)
        check_round_settled!
      end
    end

    # Appends a checked host report. A refused one leaves the file as it was, even at a lowered limit.
    def append_host!(**, &)
      @keep_limit = true
      append!(**, &)
    ensure
      @keep_limit = false
    end

    # The number of the round this exact check already recorded, so an interrupted one can be repeated.
    def host_round_number(round, base:)
      return unless data['base'] == base

      check = [round['head'], @settings, Digest::SHA256.file(round.fetch('report')).hexdigest]
      index = rounds.index do |kept|
        host_report?(kept) && kept.values_at('head', 'settings', 'report_sha256') == check &&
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
