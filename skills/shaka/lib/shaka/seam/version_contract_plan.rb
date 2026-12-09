# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../repository_config/duplicate_keys'
require_relative '../repository_config/review_schema'
require_relative 'version_contract_patch'

module Shaka
  class Seam
    # Plans the same comment-preserving rewrite for an installed contract or a recovery copy.
    class VersionContractPlan
      include VersionContractPatch

      def initialize(path, text)
        @path = path
        @text = text
        @data = parse_contract(path, text)
      end

      def legacy? = @data.is_a?(Hash) && @data['version'] == 1

      def build
        raise Error, "#{@path} is not a version 1 Shaka contract; nothing to migrate" unless legacy?

        RepositoryConfig::DuplicateKeys.check(@text, filename: @path)
        rewrites = agent_entries(@path, @data).each_with_index.map { |entry, index| rewrite_entry(@path, entry, index) }
        fields = reviewer_field_rewrites(@path, @data)
        patched = patch_contract(@path, @text, rewrites, fields)
        verify_patch!(@path, patched, rewrites, fields)
        { text: @text, patched:, rewrites:, fields: }
      end

      private

      def parse_contract(path, text)
        YAML.safe_load(text)
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message.lines.first.strip}"
      end

      def agent_entries(path, data)
        review = data['review']
        unless review.is_a?(Hash) && (review['local_review_agents'].nil? || review['local_review_agents'].is_a?(Array))
          raise Error, "#{path} review.local_review_agents must be a list to migrate"
        end

        review['local_review_agents'] || []
      end

      def rewrite_entry(path, entry, index)
        label = "#{path} review.local_review_agents[#{index}]"
        rewritten = RepositoryConfig::ReviewSchema.upgrade_entry!(entry, label)
        pair = "#{entry['provider'].to_s.strip.downcase}/#{entry['model_family'].to_s.strip.downcase}"
        { label:, from: pair, entry: rewritten }
      end

      def reviewer_field_rewrites(path, data)
        RepositoryConfig::ReviewSchema::V1_REVIEWER_FIELDS.filter_map do |path_keys|
          value = dig_field(data, path_keys)
          label = "#{path} #{path_keys.join('.')}"
          cli = RepositoryConfig::ReviewSchema.upgrade_reviewer!(value, label)
          { path_keys:, label:, from: value.strip.downcase, to: cli } if cli
        end
      end

      def dig_field(data, path_keys)
        path_keys.reduce(data) { |node, key| node.is_a?(Hash) ? node[key] : nil }
      end
    end
  end
end
