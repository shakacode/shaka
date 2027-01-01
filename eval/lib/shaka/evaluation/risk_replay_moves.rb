# frozen_string_literal: true

require_relative '../../../../skills/shaka/lib/shaka/post_implementation/risk'

module Shaka
  module Evaluation
    # Compares the two arms of a scored risk replay, case by case: whether the candidate rated lower or higher,
    # and whether it newly passes the risk gate. RiskReplayScore supplies each arm's ratings and gate counts.
    module RiskReplayMoves
      LEVELS = PostImplementationRisk::LEVELS

      module_function

      # What the candidate arm changed for each case. A case with a failed or unattempted repeat in either arm is
      # UNKNOWN, because the missing rating could be the one that moved.
      def moves(arms, plan)
        baseline, candidate = arms.values_at('baseline', 'candidate').map { |arm| arm.fetch('cases') }
        plan.fetch('cases').to_h do |id|
          [id, move(baseline.fetch(id), candidate.fetch(id), plan.fetch('repeats'))]
        end
      end

      def move(baseline, candidate, repeats)
        complete = [baseline, candidate].all? { |entry| entry.fetch('rated') >= repeats }
        gates = baseline.fetch('risk_gate').keys.to_h { |max| [max, gate_move(baseline, candidate, max, complete)] }
        { 'rating' => complete ? direction(baseline.fetch('ratings'), candidate.fetch('ratings')) : 'UNKNOWN',
          'risk_gate' => gates }
      end

      # Down when any candidate repeat rates below the baseline's lowest, since merge reads a single rating; up
      # when none does and one rates above the baseline's highest. Run-to-run spread inside the baseline's own
      # range is not a move.
      def direction(baseline, candidate)
        lowest, highest = baseline.map { |rating| rank(rating) }.minmax
        ranks = candidate.map { |rating| rank(rating) }
        return 'down' if ranks.min < lowest

        ranks.max > highest ? 'up' : 'same'
      end

      # A pass is new only when the baseline passed in no repeat; a baseline that passed sometimes already could.
      def gate_move(baseline, candidate, max, complete)
        before, after = [baseline, candidate].map { |entry| entry.dig('risk_gate', max, 'passes') }
        newly = if !complete then 'UNKNOWN'
                elsif after.zero? || before.positive? then 'no'
                else after == candidate.fetch('rated') ? 'every_repeat' : 'some_repeats'
                end
        { 'baseline_passes' => before, 'candidate_passes' => after, 'newly_passes' => newly }
      end

      # unknown counts as high, as the checkpoint treats it.
      def rank(rating) = LEVELS.index(rating) || (LEVELS.size - 1)
    end
  end
end
