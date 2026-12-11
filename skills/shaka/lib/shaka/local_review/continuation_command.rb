# frozen_string_literal: true

module Shaka
  # Reads the continuation packet or records verification of a changed tactic.
  module LocalReviewContinuationCommand
    private

    def continuation(parser)
      raise OptionParser::InvalidArgument, parser.to_s unless continuation_arguments?

      LocalReviewBudget.validate_options!(@options)
      result = LocalReviewLedger.new(@options[:ledger]).continuation(
        head: @options[:head], reviewers: @options[:reviewers], tactic: read_tactic, budget: continuation_budget
      )
      puts JSON.pretty_generate(result)
      0
    end

    def continuation_parser
      record_parser.tap do |parser|
        parser.banner = 'Usage: shaka review continuation --ledger PATH --head SHA --reviewers N [--content-file PATH]'
        parser.on('--reviewers N', Integer) { |value| @options[:reviewers] = value }
        parser.on('--max-review-executions N') { |value| @options[:max_review_executions] = value }
        parser.on('--budget-reason TEXT') { |value| @options[:budget_reason] = value }
      end
    end

    def continuation_arguments?
      @arguments.empty? && @options[:ledger] && @options[:head] && @options[:reviewers] && @options[:reviewers] >= 0
    end

    def read_tactic
      return unless @options[:content_file]

      tactic = content
      raise Error, 'Reconsideration must be an object.' unless tactic.is_a?(Hash)

      tactic
    end

    def continuation_budget
      return unless @options[:max_review_executions]

      { limit: @options[:max_review_executions].to_i, reason: @options[:budget_reason] }
    end
  end
end
