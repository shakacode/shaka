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

    def self.notice(stored, completed:)
      return [] if stored.nil?

      record = new(stored, completed:).record
      ["**Task review budget:** #{record['used']} of #{record['limit']} review starts, including failed launches. " \
       "#{CGI.escapeHTML(record['reason'])}"]
    end

    def initialize(stored, completed:, limit: nil, reason: nil)
      raise Error, 'Task review budget cannot be lower than its consumed starts.' if
        stored.nil? && limit.is_a?(Integer) && limit < completed

      @record = stored || { 'limit' => limit, 'used' => completed, 'reason' => reason }
      validate!(completed)
      return unless limit

      raise Error, 'Task review budget cannot be lower than its consumed starts.' if limit < @record['used']

      @record = @record.merge('limit' => limit, 'reason' => reason)
    end

    attr_reader :record

    def limit = record.fetch('limit')

    def check_available!
      return unless record.fetch('used') >= limit

      raise LocalReviewLedger::RoundCap,
            "Task review execution budget (#{limit}) reached; reassess before reviewing."
    end

    def consume!
      check_available!
      @record = record.merge('used' => record.fetch('used') + 1)
    end

    private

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
    class UnreconciledStarts < Error; end

    LEGACY_POSSIBLE_STARTS = %w[executable_missing credentials_missing credentials_invalid setup_failure].freeze

    def max_rounds(default)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      stored ? stored.fetch('limit') : default
    end

    private

    def check_cap!(max_rounds)
      return if rounds.map { |round| round['head'] }.uniq.size < max_rounds

      write(data.merge('local_max_rounds' => max_rounds))
      raise LocalReviewLedger::RoundCap,
            "Local review round cap (#{max_rounds}) reached; reassess the task before pushing."
    end

    def task_budget(base, selection)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      return unless stored || selection

      check_budget_adoption!(base, stored, selection)
      used = stored ? rounds.size : prior_review_starts
      LocalReviewBudget.new(stored, completed: used, **(selection || {}))
    end

    def prior_review_starts
      raise UnreconciledStarts, 'Reconcile the unreadable legacy attempt log before approving a budget.' if
        data['legacy_start_count_unknown']

      data.fetch('review_starts') { legacy_review_starts }
    end

    def legacy_review_starts = rounds.size + interrupted_starts + earlier_failed_starts

    # Preserve recoverable legacy starts before dropping their marks. An unreadable old
    # timing log prevents late approval, while ordinary review keeps counting new starts.
    def retained_start_accounting
      return data if data.key?('review_starts') || data.key?('task_budget')

      data.merge('review_starts' => legacy_review_starts)
    rescue UnreconciledStarts
      data.merge('review_starts' => rounds.size + interrupted_starts, 'legacy_start_count_unknown' => true)
    end

    def interrupted_starts
      completed = rounds.map { |round| round.values_at('head', 'reviewer') }
      running.count { |entry| own_lock?(entry) && !completed.include?(entry.values_at('head', 'reviewer')) }
    end

    # Completed reports are already in the ledger. Recover failed starts when a maintainer
    # first authorizes a total after review has begun.
    def earlier_failed_starts
      return 0 unless File.file?(attempt_log)

      File.foreach(attempt_log).count do |line|
        attempt = JSON.parse(line)
        raise JSON::ParserError, 'Expected a recorded review attempt' unless attempt.is_a?(Hash)

        earlier_failed_start?(attempt)
      end
    rescue JSON::ParserError, SystemCallError
      raise UnreconciledStarts, 'Reconcile the unreadable legacy attempt log before approving a budget.'
    end

    def earlier_failed_start?(attempt)
      return false if attempt['status'] == 'completed'

      return attempt.fetch('ledger_started') if attempt.key?('ledger_started')

      attempt['attempted'] == true || LEGACY_POSSIBLE_STARTS.include?(attempt['failure_stage'])
    end

    def check_budget_adoption!(base, stored, selection)
      raise Error, 'Task review budget belongs to another base; preserve this ledger.' if
        stored && data['base'] != base

      check_nothing_running! if selection && !stored
    end

    def review_start_accounting(base, budget)
      unless budget
        accounting = retained_start_accounting
        return accounting.merge('review_starts' => accounting.fetch('review_starts') + 1)
      end

      budget.consume!
      data.merge('base' => base, 'task_budget' => budget.record, 'local_max_rounds' => budget.limit)
    end
  end
end
