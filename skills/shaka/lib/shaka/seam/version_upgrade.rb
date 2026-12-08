# frozen_string_literal: true

require 'open3'
require 'yaml'
require_relative '../error'
require_relative '../reviewer_selection'
require_relative '../configuration'
require_relative '../repository_config/review_schema'
require_relative '../executable_file'
require_relative 'check_report'
require_relative 'version_contract_patch'

module Shaka
  class Seam
    # Upgrades the worktree's own version 1 Shaka contract to version 2 in place: `seam migrate
    # --root DIR` plans the rewrite, and `--apply` writes it. A predecessor migration still
    # needs `--from-ref`. The rewrite maps each reviewer's `provider`/`model_family` pair to
    # `cli` (`google/gemini` becomes `agy`) and drops `provider` (see VersionContractPatch);
    # it refuses an entry whose pair is not supported instead of guessing a CLI.
    module VersionUpgrade
      include VersionContractPatch

      REVIEWER_FIELDS = [%w[checkpoint reviewer], %w[pr_description opening_check reviewer]].freeze

      def upgrade_self
        layout = Configuration::Layout.worktree(root:)
        path = File.join(root, layout.contract)
        plan = upgrade_plan(path)
        return CheckReport.emit(plan_report(path, plan)) unless @options[:apply]

        apply_upgrade(path, plan)
      end

      private

      def upgrade_plan(path)
        text = read_contract(path)
        data = parse_contract(path, text)
        rewrites = agent_entries(path, data).each_with_index.map { |entry, index| rewrite_entry(path, entry, index) }
        fields = reviewer_field_rewrites(path, data)
        patched = patch_contract(path, text, rewrites, fields)
        verify_patch!(path, patched, rewrites, fields)
        RepositoryConfig.load(root:, source: patched, available_commands: Configuration::Layout::CURRENT.commands.keys)
        { text:, patched:, rewrites:, fields: }
      end

      def read_contract(path)
        File.read(path, encoding: 'UTF-8')
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
      end

      def parse_contract(path, text)
        data = YAML.safe_load(text)
        unless data.is_a?(Hash) && data['version'] == 1
          raise Error, "#{path} is not a version 1 Shaka contract; nothing to migrate"
        end

        data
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
        REVIEWER_FIELDS.filter_map do |path_keys|
          value = dig_field(data, path_keys)
          label = "#{path} #{path_keys.join('.')}"
          cli = RepositoryConfig::ReviewSchema.upgrade_reviewer!(value, label)
          { path_keys:, label:, from: value.strip.downcase, to: cli } if cli
        end
      end

      def dig_field(data, path_keys)
        path_keys.reduce(data) { |node, key| node.is_a?(Hash) ? node[key] : nil }
      end

      def plan_report(path, plan)
        report = { 'contract' => path.delete_prefix("#{root}/"), 'version' => { 'from' => 1, 'to' => 2 },
                   'reviewers' => reviewer_plans(plan), 'apply' => 'run with --apply to write the rewrite' }
        return report if plan[:fields].empty?

        report.merge('reviewer_fields' => plan[:fields].map { |item| field_plan(item) })
      end

      def reviewer_plans(plan)
        plan[:rewrites].map { |rewrite| { 'from' => rewrite[:from], 'to' => rewrite[:entry] } }
      end

      def field_plan(item)
        { 'field' => item[:path_keys].join('.'), 'from' => item[:from], 'to' => item[:to] }
      end

      def apply_upgrade(path, plan)
        mode = File.stat(path).mode & 0o777
        replace_upgrade(path, plan[:patched], plan[:text], mode)
        verify_upgrade_or_restore(path, plan, mode)
        CheckReport.emit(plan_report(path, plan).merge('apply' => 'written'))
      rescue SystemCallError => e
        raise Error, "#{path} could not be written: #{e.message}"
      end

      def replace_upgrade(path, content, expected, mode)
        Configuration.replace_contract(root:, content:, mode:) do
          Configuration::Layout.worktree(root:)
          raise Error, "#{path} changed during migration; run the command again" unless read_contract(path) == expected
        end
      end

      def verify_upgrade_or_restore(path, plan, mode)
        verify_upgraded_candidate
      rescue Shaka::Error, SystemCallError
        replace_upgrade(path, plan[:text], plan[:patched], mode)
        raise
      end

      def verify_upgraded_candidate
        output, error, status = Open3.capture3(*ExecutableFile.helper_command(shaka_command),
                                               'seam', 'check', '--root', root, '--local')
        return if status.success?

        detail = error.strip.empty? ? output.strip : error.strip
        raise Error, "upgraded seam check failed: #{detail}"
      end

      def shaka_command = File.expand_path('../../../scripts/shaka', __dir__)
    end
  end
end
