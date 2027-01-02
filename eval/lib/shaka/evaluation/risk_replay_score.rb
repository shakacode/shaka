# frozen_string_literal: true

require_relative '../../../../skills/shaka/lib/shaka/post_implementation/risk'
require_relative 'risk_replay'
require_relative 'risk_replay_moves'

module Shaka
  module Evaluation
    # Scores replayed checkpoint ratings. The rating is the model's judgment; the risk gate applies Shaka's
    # deterministic risk areas and merge.auto_merge_max_risk to it. Merge also checks verification adequacy,
    # size limits, hold labels and required checks, which this score leaves out, so a gate pass is not a merge.
    module RiskReplayScore
      THRESHOLDS = %w[low medium].freeze

      module_function

      # records: saved run records of one comparison; cases: frozen rows by id; paths: changed files by case id;
      # settings: each arm's risk areas and threshold from its settings commit, as
      # { 'high' => areas, 'medium' => areas, 'max_risk' => level }, keyed by arm; plan: the comparison's
      # planned 'arms', 'cases' and 'repeats', so an arm or run a stopped replay never reached counts as unattempted.
      def score(records:, cases:, paths:, settings:, plan:)
        by_arm = records.group_by { |record| record.fetch('arm') }
        arms = plan.fetch('arms').keys.to_h do |arm|
          [arm, arm_score(by_arm.fetch(arm, []), cases, paths, settings.fetch(arm), plan)]
        end

        arms.merge('moves' => RiskReplayMoves.moves(arms, plan), 'complete' => complete?(records, plan),
                   'routed_models' => RiskReplayRecords.routed_models(records, plan))
      end

      def complete?(records, plan)
        expected = plan.fetch('cases').size * plan.fetch('arms').size * plan.fetch('repeats')
        RiskReplayRecords.completed(records).size == expected
      end

      def resolved_results(runs) = runs.reject { |run| run['unresolved'] }
      def repeat_count(runs) = runs.map { |run| run.fetch('repeat') }.uniq.size

      # rating_counts tallies what the reviewer said; level_counts tallies what merge would read, after the risk
      # areas raise a rating and an unready checkpoint counts as unknown. Each has its shares of the arm's rated
      # repeats, since a stopped arm rates fewer than the other.
      def arm_score(runs, cases, paths, settings, plan)
        planned = planned_cases(runs, cases, paths, settings, plan)
        resolved = resolved_results(runs)
        { 'runs' => resolved.size, 'failed' => resolved.count { |run| rating(run).nil? },
          'unresolved' => runs.size - resolved.size,
          'unattempted' => planned.values.sum { |entry| entry.fetch('unattempted') }, **costs(runs),
          'configured_max_risk' => settings.fetch('max_risk'), **counts(planned.values), 'cases' => planned }
      end

      def counts(entries)
        %w[rating level].flat_map do |kind|
          tally = entries.flat_map { |entry| entry.fetch("#{kind}s") }.tally
          [["#{kind}_counts", tally], ["#{kind}_shares", shares(tally)]]
        end.to_h
      end

      # Each level's part of the rated repeats, to three places; UNKNOWN when the arm rated none.
      def shares(tally)
        rated = tally.values.sum
        rated.zero? ? 'UNKNOWN' : tally.transform_values { |count| (count.to_f / rated).round(3) }
      end

      # A case whose repeats all failed or never ran still appears.
      def planned_cases(runs, cases, paths, settings, plan)
        by_case = runs.group_by { |run| run.fetch('case') }
        plan.fetch('cases').to_h do |id|
          rated, counts = attempt_counts(by_case.fetch(id, []), plan.fetch('repeats'))
          [id, counts.merge(case_score(rated, cases.fetch(id), paths[id], settings))]
        end
      end

      def attempt_counts(attempts, repeats)
        rated = attempts.select { |run| rating(run) }
        recorded = resolved_results(attempts)
        [rated, { 'attempted' => repeat_count(recorded), 'unattempted' => repeats - repeat_count(attempts),
                  'unresolved' => attempts.size - recorded.size, 'rated' => rated.size }]
      end

      # Agreement needs at least two ratings. Merge reads a rating only from a ready checkpoint, so the gate
      # counts a report that is not ready as unknown, while agreement still uses the reviewer's rating.
      def case_score(rated, row, paths, settings)
        ratings = rated.map { |run| rating(run) }
        gated = rated.map { |run| gate_rating(run) }
        reference = row['reference']
        { 'ratings' => ratings, 'levels' => levels(gated, paths, settings), 'consistent' => consistent(ratings),
          'published' => row['published'], 'matches_published' => ratings.count(row['published']),
          'reference' => reference || 'UNKNOWN', 'against_reference' => against(ratings, reference),
          'risk_gate' => THRESHOLDS.to_h { |max| [max, gate([gated, ratings], reference, paths, settings, max)] } }
      end

      def consistent(ratings) = ratings.size < 2 ? 'UNKNOWN' : ratings.uniq.one?

      def gate_rating(run) = run.dig('result', 'ready') ? rating(run) : 'unknown'

      # Underestimates are the costly error: a rating below the maintainer's can pass the risk gate.
      def against(ratings, reference)
        return 'UNKNOWN' unless reference

        ratings.map { |rating| compare(rating, reference) }.tally
      end

      # An unknown rating is no judgment, so it is counted apart rather than credited or blamed.
      def compare(rating, reference)
        return 'abstain' if rating == 'unknown'
        return 'match' if rating == reference

        RiskReplayMoves.rank(rating) < RiskReplayMoves.rank(reference) ? 'under' : 'over'
      end

      # Passes and holds follow merge, readiness included; the errors against the reference come from the
      # reviewer's rating alone, so a hold for an unready checkpoint is not blamed on the rating.
      def gate((gated, ratings), reference, paths, settings, max)
        shipped = gated.map { |rating| passes?(rating, paths, settings, max) }
        result = { 'passes' => shipped.count(true), 'holds' => shipped.count(false) }
        return result.merge('wrong_passes' => 'UNKNOWN', 'needless_holds' => 'UNKNOWN') unless reference

        rated = ratings.map { |rating| passes?(rating, paths, settings, max) }
        wanted = passes?(reference, paths, settings, max)
        result.merge('wrong_passes' => wanted ? 0 : rated.count(true),
                     'needless_holds' => wanted ? rated.count(false) : 0)
      end

      def passes?(rating, paths, settings, max)
        PostImplementationRisk.within?(level(rating, paths, settings), max)
      end

      def level(rating, paths, settings)
        PostImplementationRisk.assess(rating, settings.fetch('high'), paths, settings.fetch('medium')).fetch('level')
      end

      def levels(ratings, paths, settings) = ratings.map { |rating| level(rating, paths, settings) }

      def costs(runs)
        { 'dollars' => total(runs) { |run| run.dig('usage', 'cache_neutral_dollars') },
          'duration_ms' => total(runs) { |run| run.dig('result', 'duration_ms') } }
      end

      # Missing usage or timing makes the total UNKNOWN rather than an undercount.
      def total(runs, &)
        values = runs.map(&)
        values.all?(Numeric) ? values.sum : 'UNKNOWN'
      end

      def rating(run) = RiskReplayRecords.rating(run)
    end
  end
end
