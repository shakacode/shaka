# frozen_string_literal: true

# Validates the optional opening-check settings in the repository contract.

require_relative 'review_schema'
require_relative 'validation'
require_relative '../defaults'
require_relative '../local_review/openrouter'
require_relative '../reviewer_settings'

module Shaka
  class RepositoryConfig
    # Validates choices for the optional, separate check of a PR opening.
    class OpeningSchema
      include Validation

      DEFAULTS = Defaults.fetch('pr_description', 'opening_check')
      KEYS = ['enabled', 'reviewer', 'model', 'effort', ReviewSchema::PROMPT_FILE].freeze

      def self.effective(settings)
        DEFAULTS.merge(settings)
      end

      def initialize(opening, label: 'pr_description.opening_check')
        @opening = opening
        @label = label
      end

      def validate(legacy_preview: false)
        mapping!(@opening, @label)
        renamed_prompt_file!(@opening, @label)
        keys!(@opening, [], KEYS, @label)
        validate_enabled
        validate_reviewer
        validate_model(legacy_preview:)
        ReviewSchema.effort_level!(@opening['effort'], "#{@label}.effort") if @opening.key?('effort')
        validate_provider_options
        return unless @opening.key?(ReviewSchema::PROMPT_FILE)

        prompt_path!(@opening[ReviewSchema::PROMPT_FILE], "#{@label}.#{ReviewSchema::PROMPT_FILE}")
      end

      private

      def validate_enabled
        return unless @opening.key?('enabled')

        enum!(@opening['enabled'], [true, false], "#{@label}.enabled must be true or false")
      end

      def validate_reviewer
        return unless @opening.key?('reviewer')

        parsed = ReviewerSelection.parse(@opening['reviewer'])
        unless parsed['model'].nil? && parsed['effort'].nil? &&
               ReviewerSelection::CLIS.include?(parsed['cli'].downcase)

          raise Error, "#{@label}.reviewer must be a supported reviewer CLI: " \
                       "#{ReviewerSelection::CLIS.join(', ')}"
        end
        @reviewer = parsed['cli'].downcase
      end

      def validate_model(legacy_preview:)
        return unless @opening.key?('model')

        raise Error, "#{@label}.model requires #{@label}.reviewer" unless @opening.key?('reviewer')

        ReviewSchema.model_name!(@opening['model'], "#{@label}.model", legacy: legacy_preview)
      end

      def validate_provider_options
        validate_grok_model
        validate_agy_effort
        return unless @reviewer == 'openrouter'

        OpenrouterReview.validate!(model: @opening['model'], effort: @opening['effort'])
      rescue Error => e
        raise Error, "#{@label}: #{e.message}"
      end

      def validate_grok_model
        return unless @reviewer == 'grok' && !@opening.key?('model')

        raise Error, "#{@label}.model is required for grok; its CLI has no default model"
      end

      def validate_agy_effort
        return unless @reviewer == 'agy' && @opening.key?('effort')

        ReviewerSettings.refuse!(ReviewerSettings.notices(@reviewer, effort: @opening['effort']))
      end
    end
  end
end
