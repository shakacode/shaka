# frozen_string_literal: true

require_relative 'review_schema'

module Shaka
  class RepositoryConfig
    # Validates only the old reviewer fields of a pinned v1 preview base.
    # The result never supplies reviewers to a task.
    module PreviewBase
      def self.project!(data)
        return unless data.is_a?(Hash) && data['version'] == 1

        data['version'] = 2
        ReviewSchema::V1_REVIEWER_FIELDS.each { |path| upgrade_field(data, path) }
        data
      end

      def self.upgrade_field(data, path)
        parent = path[0...-1].reduce(data) { |section, key| section[key] if section.is_a?(Hash) }
        return unless parent.is_a?(Hash)

        key = path.last
        cli = ReviewSchema.upgrade_reviewer!(parent[key], path.join('.'))
        parent[key] = cli if cli
      end
      private_class_method :upgrade_field

      # Apply the v1 list's shape and case-folded identity checks.
      class Reviewers
        include Validation

        IDENTITY = %w[provider model_family].freeze
        LABEL = "review.#{ReviewSchema::LOCAL_REVIEW_AGENTS}".freeze

        def initialize(reviewers) = @reviewers = reviewers

        def validate
          @reviewers.each_with_index { |entry, index| validate_entry(entry, "#{LABEL}[#{index}]") }
          duplicate = @reviewers.map { |entry| entry.values_at(*IDENTITY).join('/').downcase }.tally.find do |_, count|
            count > 1
          end
          raise Error, "#{LABEL} repeats #{duplicate.first}" if duplicate
        end

        private

        def validate_entry(entry, label)
          mapping!(entry, label)
          keys!(entry, IDENTITY, ReviewerEntrySchema::V1_ENTRY_KEYS - IDENTITY, label)
          IDENTITY.each { |key| validate_component(entry.fetch(key), "#{label}.#{key}") }
          validate_options(entry, label)
        end

        def validate_component(value, label)
          string!(value, label)
          raise Error, "#{label} must not contain '/'" if value.include?('/')
          raise Error, "#{label} must not start or end with whitespace" if value != value.strip
        end

        def validate_options(entry, label)
          prompt = ReviewSchema::PROMPT_FILE
          prompt_path!(entry[prompt], "#{label}.#{prompt}") if entry.key?(prompt)
          ReviewSchema.effort_level!(entry['effort'], "#{label}.effort") if entry.key?('effort')
          return unless entry.key?('model')

          model = entry['model']
          raise Error, "#{label}.model must be a non-empty string" unless model.is_a?(String) && !model.strip.empty?
          raise Error, "#{label}.model must not contain whitespace" if model.match?(/\s/)
        end
      end
    end
  end
end
