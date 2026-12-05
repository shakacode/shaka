# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../repository_config/review_schema'
require_relative '../reviewer_selection'
require_relative 'paths'

module Shaka
  module Configuration
    # The reviewers one machine expects to run, from ~/.agents/shaka/local-reviewers.yml. It
    # narrows setup notices and fills a model or effort the repository leaves unset; it never adds
    # a reviewer.
    class MachineReviewers
      KEYS = %w[tool model effort].freeze
      FILLS = %w[model effort].freeze

      # Nil when the file is absent or no home directory is known.
      def self.load(home:)
        return if home.nil? || home.empty?

        path = File.join(home, Paths::MACHINE_REVIEWERS)
        return unless File.exist?(path)

        new(path, read(path).each_with_index.map { |entry, index| entry!(entry, "#{path} reviewers[#{index}]") })
      end

      def self.read(path)
        data = YAML.safe_load_file(path)
        raise Error, "#{path} must set version: 1" unless data.is_a?(Hash) && data['version'] == 1
        raise Error, "#{path} reviewers must be a list" unless data['reviewers'].is_a?(Array)

        data['reviewers']
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message.lines.first.strip}"
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
      end

      def self.entry!(entry, label)
        raise Error, "#{label} must be a mapping" unless entry.is_a?(Hash)

        replaced_by_tool!(entry, label)
        unknown = entry.keys - KEYS
        raise Error, "#{label} has unknown key #{unknown.first}" unless unknown.empty?

        RepositoryConfig::ReviewerEntrySchema.tool!(entry['tool'], "#{label} tool")
        settings!(entry, label)
        entry
      end

      # `seam migrate` does not rewrite this file, so the error spells out the edit.
      def self.replaced_by_tool!(entry, label)
        return unless ReviewerSelection::IDENTITY.any? { |key| entry.key?(key) }

        family = entry['model_family'].to_s.downcase
        tool = ReviewerSelection::TOOLS.key?(family) ? family : 'TOOL'
        raise Error, "#{label} uses provider and model_family, which Shaka replaced by tool: " \
                     "remove provider and rename model_family to tool, as in `tool: #{tool}`"
      end

      # The same checks the repository's reviewer entries get.
      def self.settings!(entry, label)
        schema = RepositoryConfig::ReviewSchema
        schema.model_name!(entry['model'], "#{label} model") if entry.key?('model')
        schema.effort_level!(entry['effort'], "#{label} effort") if entry.key?('effort')
      end

      attr_reader :path

      def initialize(path, entries)
        @path = path
        @entries = entries.to_h { |entry| [identity(entry), entry] }
        raise Error, "#{path} lists a reviewer more than once" unless @entries.size == entries.size
      end

      def identities = @entries.keys

      def listed?(identity) = @entries.key?(identity.downcase)

      # The machine values a repository entry leaves unset; the repository's own values win, and a
      # reviewer the repository does not list gets none.
      def fill(repository_entry, identity)
        return {} unless repository_entry

        @entries.fetch(identity.downcase, {}).slice(*FILLS).reject { |key, _| repository_entry.key?(key) }
      end

      private

      def identity(entry) = ReviewerSelection.configured_id(entry)
    end
  end
end
