# frozen_string_literal: true

require_relative '../error'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # One review.local_review_agents entry, read once. An entry may name its reviewer by `cli`,
    # which fixes the company, or by the original `provider` and `model_family` pair. Every
    # reader gets the same pair back from #to_h, so both spellings select and launch alike.
    class ReviewerEntry
      include Validation

      # Each supported CLI with the provider and model family it runs.
      CLIS = { 'claude' => %w[anthropic claude], 'codex' => %w[openai codex], 'grok' => %w[xai grok],
               'agy' => %w[google gemini], 'openrouter' => %w[deepseek openrouter] }.freeze
      CLI = 'cli'
      PROVIDER = 'provider'
      MODEL_FAMILY = 'model_family'

      attr_reader :provider, :model_family

      # The review-only reader skips the schema, and earlier releases passed every entry through it
      # unchecked, so an invalid entry cannot stop a review or checkpoint that never uses it. An
      # entry this cannot resolve loses its provider and model family, so it matches no reviewer and
      # lends none its model, effort, or prompt; `seam check` reports it.
      def self.normalize(review)
        agents = review['local_review_agents'] if review.is_a?(Hash)
        return review unless agents.is_a?(Array)

        review.merge('local_review_agents' => agents.map { |entry| resolved(entry) })
      end

      def self.resolved(entry)
        return entry unless entry.is_a?(Hash) && entry.key?(CLI)

        new(entry, 'review.local_review_agents entry').to_h
      rescue Error
        entry.except(PROVIDER, MODEL_FAMILY)
      end
      private_class_method :resolved

      def initialize(entry, label)
        @entry = entry
        @label = label
        @provider, @model_family = entry.key?(CLI) ? from_cli : written_pair
      end

      def identity = "#{provider}/#{model_family}"

      def to_h
        { PROVIDER => provider, MODEL_FAMILY => model_family }.merge(@entry.except(CLI, PROVIDER, MODEL_FAMILY))
      end

      private

      # Without `cli` the entry reads exactly as earlier 1.x releases read it.
      def written_pair
        [PROVIDER, MODEL_FAMILY].map do |key|
          raise Error, "missing #{@label} key: #{key}" unless @entry.key?(key)

          component!(@entry[key], key)
        end
      end

      def from_cli
        cli = @entry[CLI]
        pair = CLIS[cli]
        raise Error, "#{@label}.#{CLI} must be one of #{CLIS.keys.join(', ')}" unless pair

        [PROVIDER, MODEL_FAMILY].zip(pair).map { |key, value| agree!(key, value, cli) }
      end

      # Case folds as selection folds it, and the spelling the maintainer wrote is kept.
      def agree!(key, value, cli)
        return value unless @entry.key?(key)

        written = component!(@entry[key], key)
        return written if written.downcase == value

        raise Error, "#{@label}.#{key} #{written} disagrees with #{CLI} #{cli}, which runs #{value}"
      end

      # `shaka reviewer` reads identities as PROVIDER/MODEL_FAMILY and strips each part, so a
      # padded or slash-bearing value here would not match the identity the agent passes and a
      # contributing family could pass as eligible.
      def component!(value, key)
        label = "#{@label}.#{key}"
        string!(value, label)
        raise Error, "#{label} must not contain '/'" if value.include?('/')
        raise Error, "#{label} must not start or end with whitespace" if value != value.strip

        value
      end
    end
  end
end
