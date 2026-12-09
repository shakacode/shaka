# frozen_string_literal: true

require_relative 'fallback'
require_relative '../review_coverage'
require_relative '../publication/verification_line'

module Shaka
  # Reports the coverage and sandbox limits of the rounds on the comment's latest reviewed commit.
  module LocalReviewSetupNotices
    module_function

    def lines(rounds, selection)
      policy = rounds.last.review_policy
      coverage = provider_coverage(selection, policy)
      reviewed = rounds.map(&:reviewer_provider)
      if policy && coverage['providers'].empty?
        shortfall = ReviewCoverage.shortfall(policy, rounds.map(&:reviewer_invocation), observed: reviewed)
      end
      [*ReviewCoverage.notice(coverage, reviewed, redact: LocalReviewFallback::LOCAL_PATH),
       VerificationLine.review_setup_gaps(round_reviews(rounds), shortfall:)].compact
    end

    def round_reviews(rounds)
      labels = rounds.map(&:reviewer).tally
      rounds.map do |round|
        label = round.reviewer
        label += " (round #{round.number})" if labels.fetch(label) > 1
        { 'reviewer' => label, 'reviewer_key' => round.number, 'commands' => round.commands }
      end
    end

    # Selection supplies gap reasons. The completed run supplies the trusted list for its batch.
    def provider_coverage(selection, policy)
      return selection unless policy

      raise Error, 'provider_coverage must be an object.' if selection && !selection.is_a?(Hash)

      { 'providers' => policy.fetch(ReviewCoverage::KEY), 'gaps' => selection&.fetch('gaps', []) || [] }
    end

    private_class_method :provider_coverage, :round_reviews
  end
end
