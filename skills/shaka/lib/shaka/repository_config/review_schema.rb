# frozen_string_literal: true

require_relative '../error'
require_relative '../reviewer_selection'
require_relative 'validation'
require_relative 'review_limit'
require_relative 'post_implementation_schema'
require_relative 'reviewer_entry_schema'

module Shaka
  class RepositoryConfig
    # Validates the ordered reviewer preference list and trigger policy.
    class ReviewSchema
      include Validation

      CI_REVIEW_JOBS = 'ci_review_jobs'
      LOCAL_REVIEW_AGENTS = 'local_review_agents'
      LOCAL_REVIEW_COUNT = 'local_review_count'
      PROMPT_FILE = 'replacement_prompt_file'
      CUSTOM_INSTRUCTIONS = 'custom_instructions_file'
      CLI = 'cli'
      MODEL = 'model'
      EFFORT = 'effort'
      HINT = 'hint'
      # Codex reads the effort as configuration text, and every reviewer repeats it in the attestation.
      EFFORT_LEVEL = /\A[a-z][a-z-]*\z/
      RENAMED = {
        'pace' => 'ci_review_wait',
        'ci_review_agents' => CI_REVIEW_JOBS,
        'check' => CI_REVIEW_JOBS,
        'github_action_check' => CI_REVIEW_JOBS,
        'reviewers' => LOCAL_REVIEW_AGENTS,
        'local_reviewers' => LOCAL_REVIEW_AGENTS,
        'prompt_file' => PROMPT_FILE
      }.freeze
      RETIRED = %w[model_family provider draft].freeze
      MIGRATION_GUIDE = 'skills/shaka/references/migration.md'
      V1_REVIEWER_FIELDS = [%w[checkpoint reviewer], %w[pr_description opening_check reviewer]].freeze

      # The flat metadata group became an ordered list, so name the migration rather than
      # reporting an unknown key at a seam the previous release accepted.
      def self.retired!(review)
        found = RETIRED & review.keys
        return if found.empty?

        raise Error,
              "review.#{found.first} moved into review.#{LOCAL_REVIEW_AGENTS}; see #{MIGRATION_GUIDE}"
      end

      # `check` and `reviewers` did not say which list was the GitHub Action and which was local.
      def self.renamed!(review)
        old = RENAMED.keys.find { |key| review.key?(key) }
        return unless old

        new = "review.#{RENAMED.fetch(old)}"
        raise Error, "review.#{old} moved to #{new}. #{Validation.rename_request("review.#{old}", new)}"
      end

      # The review section is also read without the schema, so each reviewer's old prompt name is refused here.
      def self.renamed_agent_prompt_files!(review)
        Array(review[LOCAL_REVIEW_AGENTS]).each_with_index do |entry, index|
          Validation.renamed_prompt_file!(entry, "review.#{LOCAL_REVIEW_AGENTS}[#{index}]")
        end
      end

      def self.effort_level!(value, label)
        return if value.is_a?(String) && value.match?(EFFORT_LEVEL)

        raise Error, "#{label} must be a level name such as medium"
      end

      # Rewrites one version 1 reviewer entry or `provider/model_family` field; see ReviewerEntrySchema.
      def self.upgrade_entry!(entry, label) = ReviewerEntrySchema.upgrade_entry!(entry, label)
      def self.upgrade_reviewer!(value, label) = ReviewerEntrySchema.upgrade_reviewer!(value, label)

      # The model is passed to the reviewer CLI as one argument.
      def self.model_name!(value, label, legacy: false)
        raise Error, "#{label} must be a non-empty string" unless value.is_a?(String) && !value.strip.empty?
        raise Error, "#{label} must not contain whitespace" if value.match?(/\s/)
        return if legacy

        raise Error, "#{label} must not contain '#', the effort separator" if value.include?('#')
        return if value.match?(ReviewerIdentity::MODEL_PATTERN)

        raise Error, "#{label} must have nonempty slash-separated model components"
      end

      def initialize(review) = @review = review

      # A seam with no native gate still declares its reviewer order, because
      # `required: none` drops the repository's named check, not the alternate-review baseline.
      def validate(legacy_preview: false)
        enum!(@review['required'])
        validate_check
        validate_review_wait
        ReviewLimit.from(@review)
        local_review_agents!(@review[LOCAL_REVIEW_AGENTS], legacy_preview:) if @review.key?(LOCAL_REVIEW_AGENTS)
        prompt_paths!(@review, [PROMPT_FILE, CUSTOM_INSTRUCTIONS], 'review')
      end

      private

      def enum!(value)
        allowed = %w[always meaningful_changes none]
        super(value, allowed, 'review.required must be always, meaningful_changes, or none')
      end

      def validate_check
        label = "review.#{CI_REVIEW_JOBS}"
        return omitted_check!(label) if @review['required'] == 'none'

        name_list!(@review[CI_REVIEW_JOBS], label, 'CI job names')
      end

      def omitted_check!(label)
        return unless @review.key?(CI_REVIEW_JOBS)

        raise Error, "#{label} must be omitted when review.required is none"
      end

      def validate_review_wait
        return unless @review.key?('ci_review_wait')
        return if %w[none one all].include?(@review['ci_review_wait'])

        raise Error, 'review.ci_review_wait must be none, one, or all'
      end

      def local_review_agents!(reviewers, legacy_preview:)
        label = "review.#{LOCAL_REVIEW_AGENTS}"
        raise Error, "#{label} must be a list" unless reviewers.is_a?(Array)
        raise Error, "#{label} must not be empty" if reviewers.empty?

        self.class.renamed_agent_prompt_files!(@review)
        return PreviewBase::Reviewers.new(reviewers).validate if legacy_preview

        reviewers.each_with_index { |entry, index| entry!(entry, index) }
        repeated!(reviewers)
      end

      # Selection folds the CLI name while preserving the model and effort for each invocation.
      def repeated!(reviewers)
        identities = reviewers.map { |entry| ReviewerIdentity.invocation_key(entry) }
        repeated = identities.tally.find { |_, count| count > 1 }
        raise Error, "review.#{LOCAL_REVIEW_AGENTS} repeats #{repeated.first}" if repeated
      end

      def entry!(entry, index)
        ReviewerEntrySchema.new(entry, index).validate
      end
    end
  end
end
