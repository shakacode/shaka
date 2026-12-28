# frozen_string_literal: true

require_relative 'error'
require_relative 'configuration'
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

    # Screen only settings the startup probe has to use. Without that probe a task
    # can still supply a model and effort at launch. Fallbacks already passed their checks.
    def refusals(agents, machine, fallbacks, root:, source:)
      confined = exclusions?(root, source)
      probe = startup_check?(source.first.review)
      (agents + Array(fallbacks)).to_h do |entry|
        id = ReviewAttestation.reviewer(entry)
        family = ReviewAttestation.family(id)
        settings = entry.merge(machine&.fill(entry) || {}) if probe && agents.include?(entry)
        [id, selection_refusal(family, settings, confined)]
      end.compact
    end

    def startup_check?(review) = review.fetch('startup_check') { Defaults.fetch('review', 'startup_check') }

    # A preview can add exclusions but cannot remove the trusted team's exclusions.
    def exclusions?(root, (config, source, _))
      RepositoryConfig::ExcludedPaths.from(config.review).any? ||
        (source[:preview_ref] && Configuration.team_excluded_paths(root:, ref: source[:trusted_ref]).any?)
    end

    # A fresh host has no export boundary. Replace both the selection note and any
    # missing-CLI guidance, without naming excluded files in the result.
    def guard_host(result, root:, source:)
      return result unless result['outcome'] == 'same_model' && exclusions?(root, source)

      note = 'No listed reviewer can run. A fresh host can read excluded files. ' \
             'Ask the user for approval before opening a fresh host or sharing the change.'
      guidance = "#{note} Without approval or a fresh host, record " \
                 '`shaka review check --head SHA --not-run-reason TEXT` and stop.'
      result.merge('note' => note, 'guidance' => guidance)
    end

    def selection_refusal(family, settings, confined)
      if confined && !LocalReviewExclusions::CONFINED.include?(family)
        return "cannot honor #{LocalReviewExclusions::LABEL}"
      end

      refusal(family, model: settings['model'], effort: settings['effort']) if settings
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
