# frozen_string_literal: true

require_relative 'ledger'
require_relative '../evidence/result'

module Shaka
  # A saved result from a ledger batch makes the other completed reviews in that batch known.
  module LocalReviewResultBatch
    module_function

    def require_complete!(reviews, root:, require_ledger:)
      results = reviews.map { |entry| entry.fetch('original') }
      omitted = results.flat_map { |result| batch_reviewers(result, root:, require_ledger:) }.uniq -
                results.map { |result| result['reviewer'].to_s.downcase }
      return if omitted.empty?

      raise Error, "#{omitted.join(', ')} also reviewed this commit in the review ledger. " \
                   'Supply each reviewer’s saved result. See review result recovery in references/local-review.md.'
    end

    def batch_reviewers(result, root:, require_ledger:)
      ledger = result['ledger']
      return ledgerless_reviewers(result, require_ledger:) unless ledger

      reviewers = read_reviewers(ledger, result, root:, require_ledger:)
      if require_ledger && reviewers.empty?
        raise Error, 'Restore the original review ledger or record its batch with review record before verification.'
      end

      reviewers.map(&:downcase)
    end

    def ledgerless_reviewers(result, require_ledger:)
      return [] unless require_ledger && result['status'] != 'reported'

      raise Error, 'Review-only verification needs a result from review run --ledger or a host report.'
    end

    def read_reviewers(ledger, result, root:, require_ledger:)
      return [] unless ledger.is_a?(String) && File.file?(ledger)

      original = LocalReviewLedger.new(Evidence::Result.local_file!(root, ledger))
      return [] if require_ledger && original.identity != result['ledger_id']

      original.batch_reviewers(result['round'], head: result['head'], reviewer: result['reviewer'],
                                                recorded: require_ledger)
    end

    private_class_method :batch_reviewers, :ledgerless_reviewers, :read_reviewers
  end
end
