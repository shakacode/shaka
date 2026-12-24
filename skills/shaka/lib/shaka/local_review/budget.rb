# frozen_string_literal: true

require_relative '../error'
require 'cgi'

module Shaka
  # A maintainer's absolute task limit survives retries and overlapping continuation prompts.
  class LocalReviewBudget
    INVALID = 'Invalid task review budget; preserve the ledger and recover its recorded authorization.'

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

      raise Error, INVALID
    end

    def valid_shape?
      record.is_a?(Hash) && record.keys.sort == %w[limit reason used] &&
        record['limit'].is_a?(Integer) && record['limit'].positive?
    end

    def valid_counts?(completed)
      record['used'].is_a?(Integer) && record['used'] >= completed
    end
  end

  # Applies the recorded task limit without changing repository policy or losing spent slots.
  module LocalReviewLedgerBudget
    def max_rounds(default)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      return stored.fetch('limit') if stored

      default == :recorded ? RepositoryConfig::ReviewLimit.from(data) : default
    end

    private

    def with_round_limit(limit)
      limit ? data.merge('local_max_rounds' => limit) : data.except('local_max_rounds')
    end

    # Both limits must survive refusal after setup, even with a recorded defect still open.
    def check_limits!(base, head, max_rounds, budget)
      if budget
        refuse_spent!(base, budget)
      elsif head != last_head
        check_cap!(self.max_rounds(max_rounds))
      end
    end

    # Saved before the refusal, so every ledger of the task sees the spent limit.
    def refuse_spent!(base, budget)
      save_task_budget(base, budget) if budget.exhausted?
      budget.check_available!
    end

    def check_cap!(max_rounds)
      return unless max_rounds
      return if rounds.map { |round| round['head'] }.uniq.size < max_rounds

      write(data.merge('local_max_rounds' => max_rounds))
      raise LocalReviewLedger::RoundCap.new(
        "Local review round cap (#{max_rounds}) reached; reassess the task before pushing.", starts: starts_used
      )
    end

    # Every start counts in the task's file, so a total chosen later already covers the earlier ones.
    # A limit an earlier Shaka version kept in this ledger applies to the task until a total replaces it.
    def task_budget(base, selection)
      own = LocalReviewBudget.record_from(data, completed: rounds.size)
      check_budget_base!(base, own)
      @task = task_count(own)
      stored = @task.key?('limit') ? @task : (own&.merge(@task) unless selection)
      return unless stored || selection

      budget = LocalReviewBudget.new(stored, completed: @task['used'], **selection.to_h)
      refuse_spent!(base, budget) if budget.record == stored
      budget
    end

    # A ledger from before the task count joins it once, with every start its records show. A count below what
    # this ledger spent of a limit was lost or rolled back, so it is refused; without a limit it is raised.
    def task_count(own)
      task = budget_file.read
      return task.merge('used' => task['used'] + legacy_starts(own)) unless data['task_counted']
      raise Error, LocalReviewBudget::INVALID if own && task['used'] < own['used']

      task.merge('used' => [task['used'], rounds.size].max)
    end

    def legacy_starts(own) = own ? own['used'] : observed_starts + running.size

    def observed_starts = rounds.size + observed_failed_starts(data)

    def starts_used = [budget_file.read['used'], observed_starts].max

    def check_budget_base!(base, own)
      raise Error, 'This ledger reviewed another base; start a new ledger beside it, which keeps the task budget.' if
        own && data['base'] != base
    end

    # The task's count is written first: an interrupted start can lose a slot but never reuse one.
    def save_task_budget(base, budget)
      budget_file.write(budget.record)
      write(data.merge('task_counted' => true, 'base' => base, 'task_budget' => budget.record,
                       'local_max_rounds' => budget.limit))
    end

    def spend_start(base, budget)
      return save_task_budget(base, budget.tap(&:consume!)) if budget

      budget_file.write(@task.merge('used' => @task['used'] + 1))
      write(data.merge('task_counted' => true))
    end

    def budget_file = @budget_file ||= LocalReviewBudgetFile.new(path)
  end
end
