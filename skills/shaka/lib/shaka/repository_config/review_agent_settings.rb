# frozen_string_literal: true

require_relative '../error'
require_relative '../reviewer_selection'

module Shaka
  class RepositoryConfig
    # Checks what a reviewer entry runs: its model, its effort, and the engine that may run them.
    module ReviewAgentSettings
      ENGINE = 'engine'

      module_function

      def validate!(entry, label)
        schema = ReviewSchema
        schema.model_name!(entry[schema::MODEL], "#{label}.#{schema::MODEL}") if entry.key?(schema::MODEL)
        schema.effort_level!(entry[schema::EFFORT], "#{label}.#{schema::EFFORT}") if entry.key?(schema::EFFORT)
        engine!(entry, label)
      end

      # OpenCode runs whatever model the entry names, so it needs one; the effort becomes its variant.
      def engine!(entry, label)
        return unless entry.key?(ENGINE)
        raise Error, "#{label}.#{ENGINE} must be #{ReviewerSelection::ENGINES.join(', ')}" unless
          ReviewerSelection::ENGINES.include?(entry[ENGINE])
        raise Error, "#{label}.model is required with #{ENGINE}: #{entry[ENGINE]}" unless entry.key?('model')
        return unless entry['model'].to_s.include?('#')

        raise Error, "#{label}.model must not name a variant; set effort instead"
      end
    end
  end
end
