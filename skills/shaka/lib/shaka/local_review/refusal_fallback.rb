# frozen_string_literal: true

require_relative '../configuration/machine_reviewers'
require_relative '../review_attestation'

module Shaka
  # A fallback in this machine's reviewer list is the user's choice after an account refuses a
  # reviewer's model, so the refusal then permits a skip; without one, the user still chooses.
  module LocalReviewRefusalFallback
    GUIDANCE = "This account refused the requested model. A fallback in this machine's reviewer list is " \
               "the user's choice: pass this reviewer as --unavailable, select again, and resolve " \
               'review consent before running the fallback.'

    private

    def with_refusal_fallback(result)
      # A completed launch returns no result.
      return result unless result&.fetch('failure_cause', nil) == 'account_model_refused' && refusal_fallback?

      result.merge('skip_evidence' => 'confirmed', 'guidance' => GUIDANCE)
    end

    def refusal_fallback?
      review = effective_review || {}
      machine = Configuration::MachineReviewers.load(home: Dir.home, root:)
      fallbacks = machine&.fallbacks(review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS],
                                     covered: machine.class.covered(review))
      Array(fallbacks).any? { !ReviewAttestation.same?(ReviewAttestation.reviewer(it), reviewer_identity) }
    end
  end
end
