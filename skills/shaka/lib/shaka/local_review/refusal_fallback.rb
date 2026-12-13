# frozen_string_literal: true

require_relative '../configuration/machine_reviewers'
require_relative '../doctor/cli_inventory'
require_relative '../review_attestation'

module Shaka
  # A fallback in this machine's reviewer list is the user's choice after an account refuses a
  # reviewer's model, so the refusal then permits a skip; without one, the user still chooses.
  module LocalReviewRefusalFallback
    GUIDANCE = "This account refused the requested model. A fallback in this machine's reviewer list is " \
               "the user's choice: pass this reviewer as --unavailable, select again, and resolve " \
               'review consent before running the fallback.'

    private

    # A checkpoint run has no requested reviewer and no selection to hand off to, so only a code
    # review's refusal is rewritten. A completed launch returns no result.
    def with_refusal_fallback(result)
      return result unless @requested_reviewer && result&.fetch('failure_cause', nil) == 'account_model_refused'
      return result unless refusal_fallback?

      result.merge('skip_evidence' => 'confirmed', 'guidance' => GUIDANCE)
    end

    # Another fallback that can take this slot: installed here and, under coverage, from the refused
    # reviewer's provider.
    def refusal_fallback?
      review = effective_review || {}
      machine = Configuration::MachineReviewers.for_checkout(root)
      return false unless machine

      covered = machine.class.covered(review)
      missing = missing_families(review, machine)
      machine.fallbacks(review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS], covered:).any? do |entry|
        substitute?(ReviewAttestation.reviewer(entry), covered, missing)
      end
    end

    # The CLIs this machine lacks, by the lookup selection uses.
    def missing_families(review, machine)
      Doctor::CliInventory.not_set_up(Doctor::CliInventory.new(root:, environment: ENV).call(review, machine:))
    end

    def substitute?(fallback, covered, missing)
      refused = reviewer_identity
      return false if ReviewAttestation.same?(fallback, refused) || missing.include?(ReviewAttestation.family(fallback))

      covered.empty? || fallback.provider.casecmp?(refused.provider)
    end
  end
end
