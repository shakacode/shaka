# frozen_string_literal: true

require 'open3'
require 'yaml'
require_relative '../error'
require_relative '../reviewer_selection'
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

      def upgrade_self
        path = Configuration.path(root, :CONTRACT)
        plan = upgrade_plan(path)
        return CheckReport.emit(plan_report(path, plan)) unless @options[:apply]

        apply_upgrade(path, plan)
      end

      private

      def upgrade_plan(path)
        text = read_contract(path)
        rewrites = agent_entries(path, parse_contract(path, text)).each_with_index.map do |entry, index|
          rewrite_entry(path, entry, index)
        end
        patched = patch_contract(path, text, rewrites)
        verify_patch!(path, patched, rewrites)
        { text:, patched:, rewrites: }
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
        unless review.is_a?(Hash) && review['local_review_agents'].is_a?(Array)
          raise Error, "#{path} has no review.local_review_agents to migrate"
        end

        review['local_review_agents']
      end

      def rewrite_entry(path, entry, index)
        label = "#{path} review.local_review_agents[#{index}]"
        rewritten = RepositoryConfig::ReviewSchema.upgrade_entry!(entry, label)
        pair = "#{entry['provider'].to_s.strip.downcase}/#{entry['model_family'].to_s.strip.downcase}"
        { label:, from: pair, entry: rewritten }
      end

      def plan_report(path, plan)
        { 'contract' => path.delete_prefix("#{root}/"), 'version' => { 'from' => 1, 'to' => 2 },
          'reviewers' => plan[:rewrites].map { |rewrite| { 'from' => rewrite[:from], 'to' => rewrite[:entry] } },
          'apply' => 'run with --apply to write the rewrite' }
      end

      def apply_upgrade(path, plan)
        mode = File.stat(path).mode & 0o777
        original = File.read(path, encoding: 'UTF-8')
        write_upgraded_contract(path, plan, mode)
        verify_upgraded_candidate
        CheckReport.emit(plan_report(path, plan).merge('apply' => 'written'))
      rescue Shaka::Error
        restore_upgraded_contract(path, original, mode)
        raise
      rescue SystemCallError => e
        raise Error, "#{path} could not be written: #{e.message}"
      end

      def write_upgraded_contract(path, plan, mode)
        File.write(path, plan[:patched])
        File.chmod(mode, path)
      end

      def restore_upgraded_contract(path, original, mode)
        File.write(path, original)
        File.chmod(mode, path)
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
