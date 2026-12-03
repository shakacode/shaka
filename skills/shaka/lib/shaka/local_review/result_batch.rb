# frozen_string_literal: true

require_relative 'ledger'
require_relative '../evidence/result'

module Shaka
  # A saved result from a ledger batch makes the other completed reviews in that batch known.
  module LocalReviewResultBatch
    module_function

    def require_complete!(reviews, root:, require_ledger:)
      results = reviews.map { |entry| entry.fetch('original') }
      batches = results.map { |result| review_batch(result, root:, require_ledger:) }
      require_same_batch!(batches) if require_ledger
      require_all_reviewers!(batches, results)
    end

    def require_all_reviewers!(batches, results)
      omitted = batches.flat_map(&:first).uniq - results.map { |result| result['reviewer'].to_s.downcase }
      return if omitted.empty?

      raise Error, "#{omitted.join(', ')} also reviewed this commit in the review ledger. " \
                   'Supply each reviewer’s saved result. See review result recovery in references/local-review.md.'
    end

    def require_same_batch!(batches)
      return if batches.map(&:last).uniq.size <= 1

      raise Error, 'Supply results from one recorded review batch for review-only verification.'
    end

    def review_batch(result, root:, require_ledger:)
      ledger = result['ledger']
      return ledgerless_batch(require_ledger:) unless ledger

      reviewers, batch_key = read_batch(ledger, result, root:, require_ledger:)
      if require_ledger && reviewers.empty?
        raise Error, 'Restore the original review ledger or record its batch with review record before verification.'
      end

      [reviewers.map(&:downcase), batch_key]
    end

    def ledgerless_batch(require_ledger:)
      return [[], nil] unless require_ledger

      raise Error, 'Review-only verification needs the original review run --ledger results for the complete batch.'
    end

    def read_batch(ledger, result, root:, require_ledger:)
      return [[], nil] unless ledger.is_a?(String) && File.file?(ledger)

      original = LocalReviewLedger.new(Evidence::Result.local_file!(root, ledger))
      return [[], nil] if require_ledger && original.identity != result['ledger_id']

      batch_details(original, result, require_ledger:)
    end

    def batch_details(original, result, require_ledger:)
      number, head, reviewer = result.values_at('round', 'head', 'reviewer')
      reviewers = original.batch_reviewers(number, head:, reviewer:, recorded: require_ledger)
      return [reviewers, nil] if reviewers.empty?

      [reviewers, [original.path, result['ledger_id'], original.rounds[number - 1]['settings']]]
    end

    private_class_method :require_all_reviewers!, :require_same_batch!, :review_batch, :ledgerless_batch,
                         :read_batch, :batch_details
  end
end
