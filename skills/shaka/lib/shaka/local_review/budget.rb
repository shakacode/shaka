# frozen_string_literal: true

require_relative '../error'
require 'cgi'

module Shaka
  # A refused start: how many the task used and, for a task budget, how many it may use.
  class LocalReviewRoundCap < Error
    attr_reader :starts, :limit, :lifetime, :restart_reason

    def initialize(message, starts:, limit: nil, lifetime: nil, restart_reason: nil)
      super(message)
      @starts = starts
      @limit = limit
      @lifetime = lifetime
      @restart_reason = restart_reason
    end
  end

  # A maintainer's limit for the current direction survives retries and overlapping continuation prompts.
  class LocalReviewBudget
    INVALID = 'Invalid task review budget; preserve the ledger and recover its recorded authorization.'

    def self.validate_options!(options)
      selected = options.values_at(:max_review_executions, :budget_reason, :restart_after, :since_restart)
      return if selected.all?(&:nil?)

      raise Error, '--max-review-executions and --budget-reason require --ledger' unless options[:ledger]

      limit, reason, restart, since = selected
      raise Error, '--max-review-executions must be a positive integer' unless limit.to_s.match?(/\A[1-9]\d*\z/)
      raise Error, '--budget-reason must explain the maintainer authorization' unless
        valid_reason?(reason)

      validate_restart!(restart, since)
    end

    def self.validate_restart!(restart, since)
      raise Error, 'Choose either --restart-after or --since-restart.' if restart && since
      return if [restart, since].compact.all? { |value| value.match?(/\A\d+\z/) }

      raise Error, '--restart-after and --since-restart require a nonnegative start count'
    end

    def self.selection(options)
      return unless options[:max_review_executions]

      { limit: options[:max_review_executions].to_i, reason: options[:budget_reason],
        restart_after: options[:restart_after]&.to_i, since_restart: options[:since_restart]&.to_i }
    end

    def self.valid_reason?(reason)
      reason.is_a?(String) && !reason.strip.empty? && reason.bytesize <= 2000 && !reason.match?(/[\r\n]/)
    end

    def self.record_from(content, completed:)
      new(content['task_budget'], completed:).record if content.key?('task_budget')
    end

    def self.notice(stored, completed:, style: :standard)
      return [] if stored.nil?

      budget = new(stored, completed:)
      if style == :compact && stored.key?('restart_after')
        return ["**Task review budget:** #{budget.starts} of #{budget.limit} starts, #{stored['used']} lifetime."]
      end

      unit = style == :progress ? 'execution slots used.' : 'review starts, including failed launches.'
      ["**Task review budget:** #{budget.starts} of #{budget.limit} #{unit} #{CGI.escapeHTML(stored['reason'])}",
       *budget.restart_notice]
    end

    def restart_notice
      return [] unless record.key?('restart_after')

      reason = record['restart_reason'] unless record['restart_reason'] == record['reason']
      ["**Lifetime starts:** #{record['used']}. Restarted after #{record['restart_after']} starts. " \
       "#{CGI.escapeHTML(reason.to_s)}"]
    end

    def initialize(stored, completed:, limit: nil, reason: nil, **direction)
      @record = stored || { 'limit' => limit, 'used' => completed, 'reason' => reason }
      validate!(completed)
      return unless limit

      authorize!(reason, **direction)
      check_total!(limit, starts)
      @record = record.merge('limit' => limit, 'reason' => reason)
    end

    attr_reader :record

    def starts = record.fetch('used') - record.fetch('restart_after', 0)

    def limit = record.fetch('limit')

    def exhausted? = starts >= limit

    def check_available!
      return unless exhausted?

      raise LocalReviewLedger::RoundCap.new(
        "Task review execution budget (#{limit}) reached; reassess before reviewing.",
        starts:, limit:, lifetime: record.fetch('used'), restart_reason: record['restart_reason']
      )
    end

    def consume!
      check_available!
      @record = record.merge('used' => record.fetch('used') + 1)
    end

    private

    def authorize!(reason, restart_after: nil, since_restart: nil)
      unless restart_after
        return if since_restart == record['restart_after']

        raise Error, 'Limit change needs --since-restart matching the current restart.'
      end
      raise Error, 'Lifetime starts changed; reassess with the maintainer.' unless restart_after == record['used']

      @record = record.merge('restart_after' => restart_after, 'restart_reason' => reason)
    end

    def check_total!(limit, used)
      raise Error, "Task review budget cannot be lower than its #{used} consumed starts." if limit < used
    end

    def validate!(completed)
      return if valid_shape? && valid_counts?(completed) && self.class.valid_reason?(record['reason'])

      raise Error, INVALID
    end

    def valid_shape?
      record.is_a?(Hash) && valid_keys? &&
        record['limit'].is_a?(Integer) && record['limit'].positive?
    end

    def valid_keys?
      return true if record.keys.sort == %w[limit reason used]

      record.keys.sort == %w[limit reason restart_after restart_reason used] &&
        record['restart_after'].is_a?(Integer) && record['restart_after'] >= 0 &&
        self.class.valid_reason?(record['restart_reason'])
    end

    def valid_counts?(completed)
      record['used'].is_a?(Integer) && record['used'] >= completed && starts >= 0
    end
  end

  # Applies the recorded task limit without changing repository policy or losing spent slots.
  module LocalReviewLedgerBudget
    RoundCap = LocalReviewRoundCap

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
      elsif head != last_head && !reserved_task_start?
        check_cap!(self.max_rounds(max_rounds))
      end
    end

    # Appending a paid review must not compare pre-restart commits with the new start limit.
    def reserved_task_start? = data.key?('task_budget') && @held&.any?

    # Saved before the refusal, so every ledger of the task sees the spent limit. A ledger that has started
    # no reviewer stays empty: a council may still use it, under the repository's own limit.
    def refuse_spent!(base, budget)
      return unless budget.exhausted?

      return budget.check_available! if @own_limit

      launched? ? save_task_budget(base, budget) : budget_file.write(budget.record)
      budget.check_available!
    end

    def check_cap!(max_rounds)
      return unless max_rounds
      return if rounds.map { |round| round['head'] }.uniq.size < max_rounds

      write(data.merge('local_max_rounds' => max_rounds)) unless @keep_limit
      raise LocalReviewLedger::RoundCap.new(
        "Local review round cap (#{max_rounds}) reached; reassess the task before pushing.", starts: starts_used
      )
    end

    # Every start counts in the task's file, so a total chosen later already covers the earlier ones.
    # A limit an earlier Shaka version kept in this ledger binds only this ledger, until a task total replaces it.
    def task_budget(base, selection)
      check_nothing_running! unless data['task_counted']
      own = LocalReviewBudget.record_from(data, completed: rounds.size)
      check_budget_base!(base, own)
      @task = task_count(own)
      @own_limit = own && !selection && !@task.key?('limit')
      return LocalReviewBudget.new(own, completed: rounds.size) if @own_limit

      shared_budget(selection)
    end

    def shared_budget(selection)
      stored = @task if @task.key?('limit')
      return unless stored || selection

      budget = LocalReviewBudget.new(stored, completed: @task['used'], **selection.to_h)
      # An unchanged limit is already durable. A refusal must preserve this ledger's last start.
      budget.check_available! if budget.record == stored
      budget
    end

    # Starts from before the task count are known only for this ledger, so they raise the count, never add to it.
    # Once a task limit is set, a count below what this ledger spent of it was lost or rolled back, so it is refused.
    def task_count(own)
      task = budget_file.read
      raise Error, LocalReviewBudget::INVALID if own && data['task_counted'] && task['used'] < own['used']

      task.merge('used' => [task['used'], own ? own['used'] : observed_starts].max)
    end

    def observed_starts = rounds.size + observed_failed_starts(data)

    def starts_used
      return 0 if host_rounds?

      [budget_file.read['used'], observed_starts].max
    end

    def check_budget_base!(base, own)
      shared = budget_file.read.key?('limit')
      if shared && uncounted_starts?(own)
        raise Error, 'The task budget does not count the earlier starts of this ledger; start a new ledger ' \
                     'beside it, which keeps the task budget.'
      end
      return if own.nil? || data['base'] == base

      raise Error, 'This ledger reviewed another base; start a new ledger beside it' \
                   "#{shared ? ', which keeps the task budget.' : ' and set the task total there again.'}"
    end

    # A total set in another ledger already leaves out what an earlier Shaka version started here.
    def uncounted_starts?(own) = !data['task_counted'] && (own || observed_starts.positive?)

    # The task's count is written first: an interrupted start can lose a slot but never reuse one.
    # A refused start can name another base, which must not replace the one the ledger's rounds reviewed.
    def save_task_budget(base, budget)
      budget_file.write(@own_limit ? next_count : budget.record)
      counted = @own_limit ? data : data.merge('task_counted' => true)
      write(counted.merge('base' => rounds.empty? ? base : data['base'], 'task_budget' => budget.record,
                          'local_max_rounds' => budget.limit))
    end

    def spend_start(base, budget)
      return save_task_budget(base, budget.tap(&:consume!)) if budget

      budget_file.write(next_count)
      write(data.merge('task_counted' => true))
    end

    def next_count = @task.merge('used' => @task['used'] + 1)

    def budget_file = @budget_file ||= LocalReviewBudgetFile.new(path)
  end
end
