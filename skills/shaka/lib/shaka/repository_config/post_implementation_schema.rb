# frozen_string_literal: true

require_relative 'validation'
require_relative '../defaults'
require_relative '../reviewer_selection'

module Shaka
  class RepositoryConfig
    # Execution choices for product validation, separate from technical review.
    class PostImplementationSchema
      include Validation

      KEY = 'post_implementation'
      SECTION = 'checkpoint'
      REPLACEMENT = 'replacement_prompt_file'
      CUSTOM = 'custom_instructions_file'
      KEYS = ['enabled', 'reviewer', 'model', 'effort', REPLACEMENT, CUSTOM].freeze
      EFFORTS = { 'codex' => %w[low medium high xhigh max],
                  'claude' => %w[low medium high xhigh max],
                  'grok' => %w[low medium high] }.freeze
      DEFAULTS = Defaults.fetch(SECTION)
      MOVED = "review.#{KEY} moved to the top-level #{SECTION} section".freeze

      # The CLI the reviewer runs, which chooses the effort levels it accepts.
      def self.cli(identity) = ReviewerSelection.parse(identity)['cli'].downcase

      # Internal readers keep finding the checkpoint under review; settings write it only as `checkpoint`.
      def self.fold(data)
        review = data.is_a?(Hash) && data['review'].is_a?(Hash) ? data['review'] : {}
        if review.key?(KEY)
          raise Error, "#{MOVED}. Tell your agent: " \
                       '"Move review.post_implementation to checkpoint in the Shaka settings."'
        end
        return review unless data.is_a?(Hash) && data.key?(SECTION)

        review.merge(KEY => data[SECTION])
      end

      # The settings a checkpoint runs with: packaged defaults, then the repository's, then this task's. The
      # default model belongs to the default reviewer, so another reviewer chosen without a model drops it.
      def self.effective(settings, overrides = {})
        configured = identity_options(settings['reviewer']).merge(settings)
        requested = identity_options(overrides['reviewer']).merge(overrides)
        choices = DEFAULTS.merge(configured).merge(requested)
        choices['reviewer'] = cli(choices.fetch('reviewer'))
        choices.delete('model') if discard_model?(configured, choices, requested)
        choices
      end

      def self.identity_options(reviewer)
        reviewer ? ReviewerSelection.parse(reviewer).slice('model', 'effort') : {}
      end

      def self.discard_model?(settings, choices, overrides)
        return false if overrides.key?('model')
        return true if choices['reviewer'] != cli(settings.fetch('reviewer', DEFAULTS.fetch('reviewer')))

        choices['reviewer'] != DEFAULTS.fetch('reviewer') && !settings.key?('model')
      end
      private_class_method :discard_model?

      # The custom instructions' path, and whether settings named it; a named file must exist, the default need not.
      def self.custom_instructions(settings) = [settings.fetch(CUSTOM, DEFAULTS.fetch(CUSTOM)), settings.key?(CUSTOM)]

      def initialize(settings, label: SECTION)
        @settings = settings
        @label = label
      end

      def validate(legacy_preview: false)
        label = @label
        mapping!(@settings, label)
        renamed_prompt_file!(@settings, label)
        keys!(@settings, [], KEYS, label)
        validate_enabled(label)
        cli = self.class.cli(@settings.fetch('reviewer', DEFAULTS.fetch('reviewer')))
        raise Error, "#{label}.reviewer must name a supported reviewer CLI" unless EFFORTS.key?(cli)

        validate_choices(label, cli, legacy_preview:)
        prompt_paths!(@settings, [REPLACEMENT, CUSTOM], label)
      end

      private

      def validate_enabled(label)
        return unless @settings.key?('enabled')
        return if [true, false].include?(@settings['enabled'])

        raise Error, "#{label}.enabled must be true or false"
      end

      def validate_choices(label, cli, legacy_preview:)
        choices = self.class.identity_options(@settings['reviewer']).merge(@settings)
        ReviewSchema.model_name!(choices['model'], "#{label}.model", legacy: legacy_preview) if choices.key?('model')
        return unless choices.key?('effort')
        return if EFFORTS.fetch(cli).include?(choices['effort'])

        raise Error, "#{label}.effort must be #{EFFORTS.fetch(cli).join(', ')} for #{cli}"
      end
    end
  end
end
