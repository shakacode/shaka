# frozen_string_literal: true

require_relative '../error'
require 'cgi'

module Shaka
  # A maintainer's absolute task limit survives retries and overlapping continuation prompts.
  class LocalReviewBudget
    def self.validate_options!(options)
      selected = options.values_at(:max_review_executions, :budget_reason)
      return if selected.all?(&:nil?)

      raise Error, '--max-review-executions and --budget-reason require --ledger' unless options[:ledger]

      limit, reason = selected
      raise Error, '--max-review-executions must be a positive integer' unless limit.to_s.match?(/\A[1-9]\d*\z/)
      raise Error, '--budget-reason must explain the maintainer authorization' unless
        valid_reason?(reason)
    end

    def self.valid_reason?(reason)
      reason.is_a?(String) && !reason.strip.empty? && reason.bytesize <= 2000 && !reason.match?(/[\r\n]/)
    end

    def self.record_from(content, completed:)
      new(content['task_budget'], completed:).record if content.key?('task_budget')
    end

    def self.notice(stored, completed:, describe_slots: false)
      return [] if stored.nil?

      record = new(stored, completed:).record
      unit = describe_slots ? 'execution slots used.' : 'review starts, including failed launches.'
      ["**Task review budget:** #{record['used']} of #{record['limit']} #{unit} " \
       "#{CGI.escapeHTML(record['reason'])}"]
    end

    def initialize(stored, completed:, limit: nil, reason: nil)
      check_total!(limit, completed) if limit && stored.nil?
      @record = stored || { 'limit' => limit, 'used' => completed, 'reason' => reason }
      validate!(completed)
      return unless limit

      check_total!(limit, @record['used'])
      @record = @record.merge('limit' => limit, 'reason' => reason)
    end

    attr_reader :record

    def limit = record.fetch('limit')

    def exhausted? = record.fetch('used') >= limit

    def check_available!
      return unless exhausted?

      raise LocalReviewLedger::RoundCap.new(
        "Task review execution budget (#{limit}) reached; reassess before reviewing.",
        starts: record.fetch('used'), limit:
      )
    end

    def consume!
      check_available!
      @record = record.merge('used' => record.fetch('used') + 1)
    end

    private

    def check_total!(limit, used)
      raise Error, "Task review budget cannot be lower than its #{used} consumed starts." if limit < used
    end

    def validate!(completed)
      return if valid_shape? && valid_counts?(completed) && self.class.valid_reason?(record['reason'])

      raise Error, 'Invalid task review budget; preserve the ledger and recover its recorded authorization.'
    end

    def valid_shape?
      record.is_a?(Hash) && record.keys.sort == %w[limit reason used] &&
        record['limit'].is_a?(Integer) && record['limit'].positive?
    end

    def valid_counts?(completed)
      record['used'].is_a?(Integer) && record['used'] >= completed && record['used'] <= record['limit']
    end
  end

  # Applies the recorded task limit without changing repository policy or losing spent slots.
  module LocalReviewLedgerBudget
    def max_rounds(default)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      return stored.fetch('limit') if stored

      default == :recorded ? RepositoryConfig::ReviewLimit.from(data) : default
    end

    # Read under this ledger's lock, so a round that lands meanwhile is counted or still marked running.
    def locked_starts = locked { recorded_starts }

    private

    # Completed rounds, launched failures, and marks a killed review left, or the larger count its limit reserved.
    def recorded_starts
      check_nothing_running!
      own = LocalReviewBudget.record_from(data, completed: rounds.size)
      [own.to_h.fetch('used', 0), observed_starts + running.size].max
    end

    def observed_starts = rounds.size + observed_failed_starts(data)

    def with_round_limit(limit)
      limit ? data.merge('local_max_rounds' => limit) : data.except('local_max_rounds')
    end

    # Both limits must survive refusal after setup, even with a recorded defect still open.
    def check_limits!(base, head, max_rounds, budget)
      if budget
        save_task_budget(base, budget) if budget.exhausted?
        budget.check_available!
      elsif head != last_head
        check_cap!(self.max_rounds(max_rounds))
      end
    end

    def check_cap!(max_rounds)
      return unless max_rounds
      return if rounds.map { |round| round['head'] }.uniq.size < max_rounds

      write(data.merge('local_max_rounds' => max_rounds))
      raise LocalReviewLedger::RoundCap.new(
        "Local review round cap (#{max_rounds}) reached; reassess the task before pushing.", starts: observed_starts
      )
    end

    # The first selection starts the shared limit from every earlier start in the directory. Without one, a
    # ledger that carries its own limit from an earlier Shaka version keeps it.
    def task_budget(base, selection)
      own = LocalReviewBudget.record_from(data, completed: rounds.size)
      check_budget_base!(base, own)
      shared = budget_file.read
      stored = shared || (own unless selection)
      return unless stored || selection

      @shares_budget = shared || selection
      budget = LocalReviewBudget.new(stored, completed: counted_starts(stored, own), **selection.to_h)
      budget.check_available! if budget.record == stored
      budget
    end

    def counted_starts(stored, own)
      return recorded_starts + budget_file.other_ledgers.sum(&:locked_starts) unless stored

      own ? own.fetch('used') : rounds.size
    end

    def check_budget_base!(base, own)
      raise Error, 'This ledger reviewed another base; start a new ledger beside it, which keeps the task budget.' if
        own && data['base'] != base
    end

    # The shared count is written first: an interrupted start can lose a slot but never reuse one.
    def save_task_budget(base, budget)
      return unless budget

      budget_file.write(budget.record) if @shares_budget
      write(data.merge('base' => base, 'task_budget' => budget.record, 'local_max_rounds' => budget.limit))
    end

    def budget_file = @budget_file ||= LocalReviewBudgetFile.new(path)
  end
end
