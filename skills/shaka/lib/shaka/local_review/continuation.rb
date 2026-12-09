# frozen_string_literal: true

require_relative 'finding'

module Shaka
  # Facts for the agent that decides how to proceed after a recorded review batch.
  class LocalReviewContinuation
    DECISIONS = %w[continue reconsider stop ask].freeze
    PROMPT = File.expand_path('../../../config/review-continuation-prompt.md', __dir__)

    def initialize(rounds, head:, reviewers:, budget:, cap:)
      @rounds = rounds
      @head = head
      @reviewers = reviewers
      @budget = budget&.merge('remaining' => budget['limit'] - budget['used'])
      @cap = cap
    end

    def packet
      { 'reviewed_head' => last_head, 'next_head' => @head, 'reviewers_needed' => @reviewers,
        'rounds' => history, 'returned_defects' => returned, 'required_decision' => required_decision,
        'budget' => @budget&.except('reason'), 'budget_block' => budget_block,
        'prompt' => File.read(PROMPT, encoding: 'UTF-8') }
    end

    def returned = @returned ||= latest.select { |finding| returned?(finding) }.map(&:id).uniq

    def record(input)
      raise Error, 'Continuation decision must be an object.' unless input.is_a?(Hash)

      choice = input['decision']
      raise Error, "Continuation decision must be one of #{DECISIONS.join(', ')}." unless DECISIONS.include?(choice)

      check_decision!(choice)
      details = { 'head' => last_head, 'next_head' => @head, 'decision' => choice, 'reason' => text(input, 'reason'),
                  'returned_defects' => returned }
      return details unless choice == 'reconsider'

      details.merge('tactic' => text(input, 'tactic'), 'verification' => text(input, 'verification'))
    end

    private

    def required_decision = ('reconsider' unless returned.empty?)

    def returned?(finding)
      finding.kind == 'defect' && (finding.fixed? || finding.open?) && previous[finding.id]&.fixed?
    end

    def last_head = @rounds.last.fetch('head')

    def batches = @batches ||= @rounds.chunk { |round| round.values_at('head', 'settings') }.map(&:last)

    def history
      batches.map do |batch|
        { 'head' => batch.first.fetch('head'),
          'reviews' => batch.map { |round| round.slice('reviewer', 'findings', 'cost') } }
      end
    end

    def findings(rounds)
      rounds.flat_map { |round| LocalReviewFinding.list(round['findings'], 'recorded finding') }
    end

    def latest = @latest ||= findings(batches.last)

    def previous = @previous ||= findings(batches[0...-1].flatten).to_h { |finding| [finding.id, finding] }

    def budget_block
      return ('execution_budget' if @budget.fetch('remaining') < @reviewers) if @budget

      'round_cap' if @head != last_head && @rounds.map { |round| round.fetch('head') }.uniq.size >= @cap
    end

    def ready_to_stop?
      @head == last_head && batches.last.size >= @reviewers && !pending? && latest.none?(&:fixed?)
    end

    def pending?
      findings(@rounds).group_by(&:id).values.any? { |copies| LocalReviewFinding.pending?(copies) }
    end

    def check_decision!(choice)
      check_next_head!(choice) if %w[continue reconsider].include?(choice)
      return unless choice == 'stop' && !ready_to_stop?

      raise Error, 'Settle findings and review the repair with the required reviewers before stopping.'
    end

    def check_next_head!(choice)
      blocked = budget_block
      raise Error, "Review cannot start: #{blocked.tr('_', ' ')}." if blocked && choice == 'continue'
      raise Error, 'Record a reconsider decision when a fixed defect returns.' if
        choice == 'continue' && required_decision
      raise Error, 'Record the reconsider decision for the revised commit.' if
        choice == 'reconsider' && @head == last_head
    end

    def text(input, key)
      value = input[key]
      return value.strip if LocalReviewBudget.valid_reason?(value)

      raise Error, "Continuation #{key} must be a nonempty single line of at most 2000 bytes."
    end
  end

  # Keeps decisions beside the findings they used and checks them before a new launch.
  module LocalReviewContinuationLedger
    def continuation(head:, reviewers:, decision: nil)
      locked do
        check_continuation_batch!
        facts = continuation_facts(head, reviewers)
        decision ? save_continuation(facts.record(decision)) : facts.packet
      end
    end

    private

    def continuation_facts(head, reviewers)
      budget = LocalReviewBudget.record_from(data, completed: rounds.size)
      cap = data.fetch('local_max_rounds', RepositoryConfig::ReviewLimit::DEFAULT)
      LocalReviewContinuation.new(rounds, head:, reviewers:, budget:, cap:)
    end

    def check_continuation_batch!
      check_nothing_running!
      raise Error, 'The ledger has no review to evaluate.' if rounds.empty?

      return if batch.all? { |index| recorded?(rounds[index]) }

      raise Error, 'Record the whole review batch before deciding what comes next.'
    end

    def save_continuation(entry)
      prior = data.fetch('continuations', [])
      write(data.merge('continuations' => prior + [entry])) unless prior.last == entry
      entry
    end

    def latest_continuation
      data.fetch('continuations', []).reverse.find { |entry| entry['head'] == last_head }
    end

    def check_continuation_pause!(entry)
      choice = entry&.fetch('decision')
      return unless %w[stop ask].include?(choice)

      raise Error, "Review continuation is #{choice}; record a new decision before another review."
    end

    def verified_tactic?(entry, head, returned)
      entry&.values_at('decision', 'next_head', 'returned_defects') == ['reconsider', head, returned]
    end

    def check_continuation!(head)
      return if rounds.empty?

      entry = latest_continuation
      check_continuation_pause!(entry)
      return if head == last_head

      returned = continuation_facts(head, 1).returned
      return if returned.empty? || verified_tactic?(entry, head, returned)

      raise Error, 'A fixed defect returned. Record a verified change of tactic with shaka review continuation.'
    end
  end
end
