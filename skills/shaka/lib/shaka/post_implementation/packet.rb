# frozen_string_literal: true

require_relative '../error'
require_relative '../post_implementation_report'
require_relative '../publication/intent_verification'
require_relative '../publication/risk_review'

module Shaka
  # The checkpoint reads the description content, so it judges exactly what the maintainer reads.
  module PostImplementationPacket
    # Only these are the checkpoint's own; the description already states the problem, scope, and proof.
    OWN = %w[audience repair_history benefit_evidence counter_evidence cost_tally smallest_alternative].freeze
    LISTS = %w[evidence maintainer_decisions].freeze
    WRITTEN_TWICE = %w[problem outcome validation].freeze

    module_function

    def build(content)
      raise Error, 'Checkpoint content must be the description content object' unless content.is_a?(Hash)

      written_twice!(content)
      IntentVerification.render(content.except('wip'))
      # Flagged code and a risk record render under Risk and review, which applies their shape checks.
      RiskReview.render(content, nil)
      raise Error, 'Checkpoint content needs a non-empty summary' unless text?(content['summary'])

      own = own(content['checkpoint'])
      content.slice('summary', 'intent', 'verification').merge(own.slice(*OWN, *LISTS))
    end

    def written_twice!(content)
      stale = content.keys & WRITTEN_TWICE
      raise Error, "Checkpoint content states #{stale.join(', ')} in intent and verification instead" if stale.any?
    end

    # Optional lists carry extra factual evidence and recorded maintainer decisions outside value evidence.
    def own(checkpoint)
      missing = checkpoint.is_a?(Hash) ? OWN.reject { |key| text?(checkpoint[key]) } : OWN
      raise Error, "Checkpoint content needs checkpoint #{missing.join(', ')} as non-empty strings" if missing.any?

      LISTS.each { |key| string_list!(checkpoint, key) }
      checkpoint
    end

    def string_list!(checkpoint, key)
      items = checkpoint.fetch(key, [])
      return if items.is_a?(Array) && items.all? { |entry| text?(entry) }

      raise Error, "Checkpoint #{key} must be a list of non-empty strings"
    end

    def text?(value) = PostImplementationReport.text?(value)
  end
end
