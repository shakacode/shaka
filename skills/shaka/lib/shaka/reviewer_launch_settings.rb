# frozen_string_literal: true

require_relative 'error'
require_relative 'review_attestation'
require_relative 'reviewer_settings'
require_relative 'repository_config/review_schema'
require_relative 'local_review/openrouter'
require_relative 'local_review/exclusions'

module Shaka
  # The settings checks a local review makes before it launches. Fallback eligibility uses the
  # same checks, so a machine entry the run would refuse never fills a slot.
  module ReviewerLaunchSettings
    module_function

    # Use the startup probe's effective settings, retaining the original identity for selection.
    def refusals(entries, machine, root:, source:)
      confined = exclusions?(root, source)
      entries.to_h do |entry|
        id = ReviewAttestation.reviewer(entry)
        settings = entry.merge(machine&.fill(entry) || {})
        [id, selection_refusal(ReviewAttestation.family(id), settings, confined)]
      end.compact
    end

    # A preview can add exclusions but cannot remove the trusted team's exclusions.
    def exclusions?(root, (config, source, _))
      RepositoryConfig::ExcludedPaths.from(config.review).any? ||
        (source[:preview_ref] && Configuration.team_excluded_paths(root:, ref: source[:trusted_ref]).any?)
    end

    def selection_refusal(family, settings, confined)
      if confined && !LocalReviewExclusions::CONFINED.include?(family)
        return "cannot honor #{LocalReviewExclusions::LABEL}"
      end

      refusal(family, model: settings['model'], effort: settings['effort'])
    end

    # Raises naming the first setting the run would refuse.
    def check!(identity, model:, effort:)
      OpenrouterReview.validate!({ model:, effort: }) if identity == 'deepseek/openrouter'
      raise Error, '--model is required for xai/grok' if identity == 'xai/grok' && model.to_s.empty?

      RepositoryConfig::ReviewSchema.effort_level!(effort, '--effort') if effort
      ReviewerSettings.refuse!(ReviewerSettings.notices(identity, model:, effort:))
    end

    # Why the run would refuse these settings, or nil when it would start.
    def refusal(identity, model:, effort:)
      check!(identity, model:, effort:)
      nil
    rescue Error => e
      e.message
    end
  end
end
