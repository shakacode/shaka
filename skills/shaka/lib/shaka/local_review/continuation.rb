# frozen_string_literal: true

require_relative 'finding'
require_relative '../packaged_text'

module Shaka
  # Summarizes completed review batches without deciding whether their findings warrant another review.
  class LocalReviewContinuation
    def initialize(rounds)
      @batches = rounds.chunk { |round| round.values_at('head', 'settings') }.map(&:last)
    end

    def packet(head:, reviewers:, budget:)
      { 'reviewed_head' => reviewed_head, 'next_head' => head, 'reviewers_needed' => reviewers,
        'rounds' => history, 'returned_defects' => returned, 'budget' => budget,
        'budget_block' => budget_block(reviewers, budget),
        'prompt' => PackagedText.render('review-continuation-prompt.md') }
    end

    def returned
      histories.filter_map { |id, occurrences| id if returned?(occurrences) }
    end

    def repairs
      histories.filter_map do |id, occurrences|
        finding, batch = occurrences.last
        id if finding.fixed? && batch == @batches.size - 1 && returned?(occurrences)
      end
    end

    def reconsideration(head, input)
      raise Error, 'Reconsideration must be an object.' unless input.is_a?(Hash)
      raise Error, 'Record the reconsideration for the revised commit.' if head == reviewed_head

      { 'reviewed_head' => reviewed_head, 'next_head' => head, 'returned_defects' => repairs,
        'tactic' => text(input, 'tactic'), 'verification' => text(input, 'verification') }
    end

    private

    def reviewed_head = @batches.last&.first&.fetch('head')

    def returned?(occurrences)
      finding, batch = occurrences.last
      repair_owed = finding.disposition == 'open' || (finding.fixed? && batch == @batches.size - 1)
      return false unless finding.kind == 'defect' && repair_owed

      occurrences.any? { |earlier, earlier_batch| earlier_batch < batch && earlier.fixed? }
    end

    def histories
      @histories ||= indexed_findings.group_by { |finding, _index| finding.id }
    end

    def indexed_findings
      @batches.each_with_index.flat_map do |batch, index|
        findings(batch).map { |finding| [finding, index] }
      end
    end

    def history
      @batches.map do |batch|
        { 'head' => batch.first.fetch('head'),
          'reviews' => batch.map { |round| round.slice('reviewer', 'findings', 'cost') } }
      end
    end

    def findings(rounds)
      rounds.flat_map { |round| LocalReviewFinding.list(round['findings'], 'recorded finding') }
    end

    def budget_block(reviewers, budget)
      'execution_budget' if budget && budget.fetch('remaining') < reviewers
    end

    def text(input, key)
      value = input[key]
      return value.strip if LocalReviewBudget.valid_reason?(value)

      raise Error, "Reconsideration #{key} must be a nonempty single line of at most 2000 bytes."
    end
  end

  # Requires a recorded change in tactic before another launch when a fixed defect returns.
  module LocalReviewContinuationLedger
    def continuation(head:, reviewers:, tactic: nil, budget: nil)
      locked do
        check_nothing_running!
        continuation = LocalReviewContinuation.new(rounds)
        return save_reconsideration(continuation, head, tactic) if tactic

        continuation.packet(head:, reviewers:, budget: projected_review_budget(budget))
      end
    end

    private

    def check_continuation_batch!
      raise Error, 'The ledger has no review to evaluate.' if rounds.empty?

      return if batch.all? { |index| recorded?(rounds[index]) }

      raise Error, 'Record the whole review batch before deciding what comes next.'
    end

    def projected_review_budget(selection)
      budget = task_budget(data['base'], selection)
      return unless budget

      used = budget.record.fetch('used')
      { 'used' => used, 'limit' => budget.limit, 'remaining' => budget.limit - used }
    end

    def save_reconsideration(continuation, head, tactic)
      check_continuation_batch!
      entry = continuation.reconsideration(head, tactic)
      write(data.merge('reconsideration' => entry))
      entry
    end

    def check_continuation!(head)
      return if rounds.empty? || head == last_head

      returned = LocalReviewContinuation.new(rounds).repairs
      return if returned.empty?
      return if data['reconsideration']&.values_at('reviewed_head', 'next_head', 'returned_defects') ==
                [last_head, head, returned]

      raise Error, 'A fixed defect returned. Record a verified change of tactic with shaka review continuation.'
    end
  end
end
