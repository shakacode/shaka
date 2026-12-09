# frozen_string_literal: true

require_relative 'review_schema'

module Shaka
  class RepositoryConfig
    # Validate a v1 preview base by projecting its reviewer fields into the
    # current schema in memory. The caller discards the result.
    module PreviewBase
      # V1 allowed these CLIs to get their model from the task. These labels
      # satisfy only the projected shape check and never reach reviewer selection.
      MISSING_MODELS = { 'grok' => 'preview-only', 'openrouter' => OpenrouterReview::MODEL }.freeze

      module_function

      def upgrade!(data)
        return unless data.is_a?(Hash) && data['version'] == 1

        data['version'] = 2
        upgrade_agents(data['review'])
        ReviewSchema::V1_REVIEWER_FIELDS.each { |path| upgrade_field(data, path) }
      end

      def upgrade_agents(review)
        return unless review.is_a?(Hash) && review[ReviewSchema::LOCAL_REVIEW_AGENTS].is_a?(Array)

        key = ReviewSchema::LOCAL_REVIEW_AGENTS
        review[key] = review[key].map.with_index do |entry, index|
          projected = ReviewSchema.upgrade_entry!(entry, "review.#{key}[#{index}]")
          model = MISSING_MODELS[projected['cli']]
          projected['model'] = model if model && !projected.key?('model')
          projected
        end
      end

      def upgrade_field(data, path)
        parent = path[0...-1].reduce(data) { |section, key| section[key] if section.is_a?(Hash) }
        return unless parent.is_a?(Hash)

        key = path.last
        cli = ReviewSchema.upgrade_reviewer!(parent[key], path.join('.'))
        parent[key] = cli if cli
      end
      private_class_method :upgrade_agents, :upgrade_field
    end
  end
end
