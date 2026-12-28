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

    def task_model_flag(flags, options)
      flags.on('--task-model CLI/MODEL', 'Task model for a reviewer listed without a model; repeatable') do |value|
        id = ReviewAttestation.parse(value)
        raise Error, '--task-model needs CLI/MODEL' unless id.model

        models = options[:task_models] ||= {}
        raise Error, "Repeated --task-model for #{id.cli}" if models.key?(id.cli)

        models[id.cli] = id.model
      end
    end

    def validate_models!(agents, models)
      models.each_key do |cli|
        next if ReviewAttestation.entry(agents, ReviewAttestation.parse(cli))

        raise Error, "--task-model requires a repository entry for #{cli} without a model"
      end
    end

    # Match by the configured identity before applying the task model and machine defaults.
    def effective(entry, machine, models, agents)
      return entry.dup unless agents.include?(entry) # A fallback already carries its own launch settings.

      model = models[ReviewAttestation.reviewer(entry).cli] unless entry['model']
      entry = entry.merge('model' => model) if model
      entry.merge(machine&.fill(entry) || {})
    end

    def startup_check?(review) = review.fetch('startup_check') { Defaults.fetch('review', 'startup_check') }

    # Use the startup probe's effective settings, retaining the original identity for selection.
    def refusals(entries, machine, root:, source:, models:)
      review = source.first.review
      agents = Array(review['local_review_agents'])
      validate_models!(agents, models)
      confined = exclusions?(root, source)
      entries.to_h do |entry|
        id = ReviewAttestation.reviewer(entry)
        settings = effective(entry, machine, models, agents)
        # Without a probe the task can still supply --effort at launch.
        settings.delete('effort') unless startup_check?(review)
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
