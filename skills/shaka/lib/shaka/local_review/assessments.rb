# frozen_string_literal: true

require_relative 'assessment'
require_relative 'bundle'
require_relative 'report_identity'

module Shaka
  # Interprets only explicit judgments. Superseded entries remain in the retained record.
  class LocalReviewAssessments
    ATTENTION = %w[action_required decision_required].freeze
    attr_reader :entries

    def initialize(content)
      @rounds = content.fetch('rounds')
      @assessment_rounds = LocalReviewAssessmentReferences.round_bindings(content)
      @entries = PublicationText.list(content['assessments'], 'assessments')
                                .map { |entry| LocalReviewAssessment.new(entry) }
      check_order!
    end

    def active
      superseded = entries.flat_map(&:supersedes)
      entries.reject { |entry| superseded.include?(entry.id) }
    end

    def for_finding(id) = active.select { |entry| entry.finding == id }

    def attention?(id)
      conflict?(id) || for_finding(id).any? do |entry|
        ATTENTION.include?(entry.data['attention']) || !available?(entry)
      end
    end

    def conflict?(id)
      for_finding(id).combination(2).any? { |left, right| disagree?(left, right) }
    end

    def available?(entry, rounds = @rounds)
      return !recommendation_round_index(entry, rounds).nil? if entry.recommendation

      rounds.any? { |round| round.fetch('findings', []).any? { |finding| finding['id'] == entry.finding } }
    end

    def historically_available?(entry)
      available?(entry, historical_rounds)
    end

    def historical_rounds
      @historical_rounds ||= @rounds.map do |round|
        kept = LocalReviewBundle.earlier_findings(round).flatten(1) + round.fetch('findings', [])
        round.merge('findings' => kept)
      end
    end

    def assessment_round(entry) = @assessment_rounds[entry.id]

    def recommendation_round_index(entry, rounds = @rounds, retained: true)
      ref = entry.recommendation
      indexes = recommendation_candidates(rounds, entry.finding, ref)
      saved_round = assessment_round(entry) if retained
      return indexes.find { |index| index + 1 == saved_round } if saved_round

      matches = LocalReviewReportIdentity.round_indexes(rounds, indexes, ref.fetch('reviewer'))
      # A later settings re-review can repeat a cited recommendation. A saved label still
      # points to the first matching batch. New ambiguous references need a round number.
      matches = original_batch(rounds, matches) if retained && matches.any?
      matches.first if matches.one?
    end

    def check_append!(entry)
      round_index = recommendation_round_index(entry, retained: false) if entry.recommendation
      available = entry.recommendation ? !round_index.nil? : available?(entry)
      raise Error, 'Assessment references an unavailable finding or recommendation.' unless available

      check_supersedes!(entry)
      round_index + 1 if round_index
    end

    def check_triage!(updated)
      missing = active.find { |entry| available?(entry) && !available?(entry, updated) }
      return unless missing

      raise Error,
            "Assessment #{missing.id} still references this finding or reviewer mapping; supersede it first."
    end

    private

    def check_order!
      seen = []
      entries.each do |entry|
        raise Error, 'Assessment IDs must be unique and supersede only earlier entries.' if
          seen.include?(entry.id) || (entry.supersedes - seen).any?

        seen << entry.id
      end
    end

    def check_supersedes!(entry)
      raise Error, 'Assessment supersedes must name earlier entries in this ledger.' unless
        (entry.supersedes - entries.map(&:id)).empty? && !entry.supersedes.include?(entry.id)
    end

    def recommendation_candidates(rounds, id, ref)
      rounds.each_index.select do |index|
        round = rounds.fetch(index)
        round['head'] == ref['head'] && round.fetch('findings', []).any? do |finding|
          finding['id'] == id && finding['reported_as'] == ref['reported_as']
        end
      end
    end

    def original_batch(rounds, matches) = matches.chunk { |index| rounds.fetch(index).values_at('settings') }.first.last

    def disagree?(left, right)
      a = left.data
      b = right.data
      return true if different?(a, b, 'problem')
      return false if left.recommendation && right.recommendation &&
                      recommendation_key(left) != recommendation_key(right)

      other_judgments_differ?(a, b)
    end

    def recommendation_key(entry)
      index = recommendation_round_index(entry, historical_rounds)
      index ? [index, entry.recommendation.fetch('reported_as')] : entry.recommendation
    end

    def other_judgments_differ?(left, right)
      %w[remedy implementation attention].any? { |key| different?(left, right, key) } ||
        %w[taken commits attribution].any? do |key|
          different?(left.fetch('action', {}), right.fetch('action', {}), key)
        end
    end

    def different?(left, right, key) = left.key?(key) && right.key?(key) && left[key] != right[key]
  end
end
