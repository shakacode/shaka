# frozen_string_literal: true

require_relative '../error'
require_relative '../local_review/openrouter'
require_relative '../reviewer_identity'
require_relative '../reviewer_selection'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # Validates one reviewer entry of the ordered preference list, and rewrites version 1
    # entries to the version 2 shape.
    class ReviewerEntrySchema
      include Validation

      # Version 1 named the CLI `model_family` and its model provider `provider`.
      RETIRED_ENTRY_KEYS = %w[provider model_family].freeze
      REQUIRED_MODEL_CLIS = %w[grok openrouter].freeze
      HINT_LIMIT = 200
      V1_ENTRY_KEYS = %w[provider model_family model effort replacement_prompt_file].freeze
      V1_TO_CLI = {
        'openai/codex' => 'codex',
        'anthropic/claude' => 'claude',
        'xai/grok' => 'grok',
        'deepseek/openrouter' => 'openrouter',
        'google/gemini' => 'agy'
      }.freeze

      # Rewrites one version 1 reviewer entry to its version 2 shape: each supported pair maps
      # to its CLI (`google/gemini` becomes `agy`) and `provider` drops away. Refuses an
      # unsupported pair instead of guessing a CLI, so callers that keep the original on failure
      # still report the entry precisely.
      def self.upgrade_entry!(entry, label)
        unless entry.is_a?(Hash)
          raise Error, "#{label} must be a mapping to migrate; see #{ReviewSchema::MIGRATION_GUIDE}"
        end

        extra = entry.keys - V1_ENTRY_KEYS
        unless extra.empty?
          raise Error, "#{label} has unknown key #{extra.first}; migrate it by hand, see " \
                       "#{ReviewSchema::MIGRATION_GUIDE}"
        end

        pair(entry, label)
      end

      # Maps a version 1 `provider/model_family` reviewer string (such as `checkpoint.reviewer` or
      # `pr_description.opening_check.reviewer`) to its version 2 CLI, returning nil when the value
      # is already a bare CLI and refusing an unsupported pair instead of guessing.
      def self.upgrade_reviewer!(value, label)
        return nil unless value.is_a?(String) && value.include?('/')

        provider, family, extra = value.split('/', 3).map(&:strip)
        cli = extra.nil? ? v1_cli(provider, family) : nil
        return cli if cli

        raise Error, "#{label} uses #{value.inspect}, which no supported CLI runs; name the cli by hand, see " \
                     "#{ReviewSchema::MIGRATION_GUIDE}, instead of guessing one"
      end

      def self.pair(entry, label)
        cli = v1_cli(entry['provider'].to_s.strip, entry['model_family'].to_s.strip)
        return rewritten(entry, cli) if cli

        raise Error, "#{label} pairs #{entry['provider'].inspect} with #{entry['model_family'].inspect}, " \
                     'which no supported CLI runs; name the cli by hand, see ' \
                     "#{ReviewSchema::MIGRATION_GUIDE}, instead of guessing one"
      end

      def self.v1_cli(provider, family)
        return nil if provider.empty? || family.empty?

        V1_TO_CLI["#{provider.downcase}/#{family.downcase}"]
      end

      def self.rewritten(entry, cli)
        { 'cli' => cli }.tap do |rewritten|
          %w[model effort replacement_prompt_file].each { |key| rewritten[key] = entry[key] if entry.key?(key) }
        end
      end

      # The configured model must be valid even when a task supplies an override.
      def self.validate_model_settings!(entry, label)
        cli = entry[ReviewSchema::CLI].to_s.downcase
        required = REQUIRED_MODEL_CLIS.include?(cli)
        return unless required || entry.key?(ReviewSchema::MODEL)

        model = entry.fetch(ReviewSchema::MODEL) { raise Error, "#{label}.model is required for the #{cli} reviewer" }
        ReviewSchema.model_name!(model, "#{label}.#{ReviewSchema::MODEL}")
        OpenrouterReview.validate!(model:, effort: entry[ReviewSchema::EFFORT]) if cli == 'openrouter'
      end

      private_class_method :pair, :rewritten, :v1_cli

      def self.retired_entry_keys!(entry, label)
        old = RETIRED_ENTRY_KEYS & entry.keys
        return if old.empty?

        raise Error, "#{label}.#{old.first} is a version 1 key; name the #{ReviewSchema::CLI} instead and see " \
                     "#{ReviewSchema::MIGRATION_GUIDE}, or run `shaka seam migrate --apply` to rewrite the entry. " \
                     'For individual settings, pass --ref SHA from the verified default branch.'
      end

      def self.hint!(value, label)
        return if value.is_a?(String) && !value.strip.empty? && value.length <= HINT_LIMIT && !value.match?(/[\r\n]/)

        raise Error, "#{label} must be 1 to #{HINT_LIMIT} characters of plain single-line text"
      end

      def initialize(entry, index)
        @entry = entry
        @label = "review.#{ReviewSchema::LOCAL_REVIEW_AGENTS}[#{index}]"
      end

      def validate
        mapping!(@entry, @label)
        self.class.retired_entry_keys!(@entry, @label)
        keys!(@entry, [ReviewSchema::CLI],
              [ReviewSchema::MODEL, ReviewSchema::EFFORT, ReviewSchema::HINT, ReviewSchema::PROMPT_FILE], @label)
        cli!
        optional!
      end

      private

      def cli!
        value = @entry[ReviewSchema::CLI]
        label = "#{@label}.#{ReviewSchema::CLI}"
        string!(value, label)
        raise Error, "#{label} must not contain '/'" if value.include?('/')
        raise Error, "#{label} must not start or end with whitespace" if value != value.strip
        return if ReviewerIdentity::CLIS.include?(value.downcase)

        raise Error, "#{label} must be a supported CLI: #{ReviewerIdentity::CLIS.join(', ')}"
      end

      def optional!
        schema = ReviewSchema
        if @entry.key?(schema::PROMPT_FILE)
          prompt_path!(@entry[schema::PROMPT_FILE],
                       "#{@label}.#{schema::PROMPT_FILE}")
        end
        self.class.validate_model_settings!(@entry, @label)
        schema.effort_level!(@entry[schema::EFFORT], "#{@label}.#{schema::EFFORT}") if @entry.key?(schema::EFFORT)
        self.class.hint!(@entry[schema::HINT], "#{@label}.#{schema::HINT}") if @entry.key?(schema::HINT)
      end
    end
  end
end
