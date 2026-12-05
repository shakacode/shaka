# frozen_string_literal: true

require_relative '../error'
require_relative '../reviewer_selection'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # One review.local_review_agents entry: the tool Shaka launches and that reviewer's own settings.
    class ReviewerEntrySchema
      include Validation

      TOOL = ReviewerSelection::TOOL

      # Before 2.0 an entry named its tool as model_family beside the tool's provider.
      def self.replaced_by_tool!(entry, label)
        return unless ReviewerSelection::IDENTITY.any? { |key| entry.key?(key) }

        raise Error, "#{label}.provider and model_family were replaced by tool, which names the reviewer CLI; " \
                     'Shaka derives the provider from it. For team settings, run `shaka seam migrate --apply`; ' \
                     'for individual settings, make that edit by hand. See skills/shaka/references/migration.md'
      end

      def self.tool!(value, label)
        return if ReviewerSelection::TOOLS.key?(value)

        raise Error, "#{label} must be one of #{ReviewerSelection::TOOLS.keys.join(', ')}"
      end

      def initialize(entry, label)
        @entry = entry
        @label = label
      end

      def validate
        mapping!(@entry, @label)
        self.class.replaced_by_tool!(@entry, @label)
        keys!(@entry, [TOOL], settings, @label)
        self.class.tool!(@entry[TOOL], "#{@label}.#{TOOL}")
        settings!
      end

      private

      # ReviewSchema loads this file before it defines these names.
      def settings = [ReviewSchema::PROMPT_FILE, ReviewSchema::MODEL, ReviewSchema::EFFORT]

      def settings!
        prompt_file, model, effort = settings
        prompt_path!(@entry[prompt_file], "#{@label}.#{prompt_file}") if @entry.key?(prompt_file)
        ReviewSchema.model_name!(@entry[model], "#{@label}.#{model}") if @entry.key?(model)
        ReviewSchema.effort_level!(@entry[effort], "#{@label}.#{effort}") if @entry.key?(effort)
      end
    end
  end
end
