# frozen_string_literal: true

require 'open3'
require_relative '../error'
require_relative '../configuration'
require_relative '../executable_file'
require_relative 'check_report'
require_relative 'private_recovery'
require_relative 'version_contract_plan'

module Shaka
  class Seam
    # Upgrades the worktree's own version 1 Shaka contract to version 2 in place: `seam migrate
    # --root DIR` plans the rewrite, and `--apply` writes it. A predecessor migration still
    # needs `--from-ref`. The rewrite maps each reviewer's `provider`/`model_family` pair to
    # `cli` (`google/gemini` becomes `agy`) and drops `provider` (see VersionContractPatch);
    # it refuses an entry whose pair is not supported instead of guessing a CLI.
    module VersionUpgrade
      def upgrade_self
        layout = Configuration::Layout.worktree(root:)
        path = File.join(root, layout.contract)
        private_ref = private_upgrade_ref
        plan = upgrade_plan(path, private_ref)
        return CheckReport.emit(plan_report(path, plan)) unless @options[:apply]

        apply_upgrade(path, plan, private_ref)
      end

      private

      def upgrade_plan(path, private_ref)
        plan = VersionContractPlan.new(path, read_contract(path)).build
        verify_upgrade_plan(plan.fetch(:patched), private_ref)
        plan
      end

      def verify_upgrade_plan(source, private_ref)
        return CheckReport.private_settings(root:, ref: private_ref, candidate_source: source) if private_ref

        RepositoryConfig.new(root:).load(source:)
      end

      def read_contract(path)
        File.binread(path).force_encoding(Encoding::UTF_8)
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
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

      def apply_upgrade(path, plan, private_ref)
        if private_ref
          PrivateRecovery.new(root:).with_migration_backup(plan.fetch(:text)) do |directory|
            install_upgrade(path, plan, private_ref, staging: directory)
          end
        else
          install_upgrade(path, plan, private_ref)
        end
        CheckReport.emit(plan_report(path, plan).merge('apply' => 'written'))
      rescue SystemCallError => e
        raise Error, "#{path} could not be written: #{e.message}"
      end

      def install_upgrade(path, plan, private_ref, staging: nil)
        mode = File.stat(path).mode & 0o777
        replace_upgrade(path, plan[:patched], plan[:text], mode, staging:)
        verify_upgrade_or_restore(path, plan, mode, private_ref, staging:)
      end

      def replace_upgrade(path, content, expected, mode, staging:)
        Configuration.replace_contract(root:, content:, mode:, staging:) do
          Configuration::Layout.worktree(root:)
          raise Error, "#{path} changed during migration; run the command again" unless read_contract(path) == expected
        end
      end

      def verify_upgrade_or_restore(path, plan, mode, private_ref, staging:)
        verify_upgraded_candidate(private_ref)
      rescue Shaka::Error, SystemCallError
        replace_upgrade(path, plan[:text], plan[:patched], mode, staging:)
        raise
      end

      def verify_upgraded_candidate(private_ref)
        return CheckReport.private_settings(root:, ref: private_ref) if private_ref

        output, error, status = Open3.capture3(*ExecutableFile.helper_command(shaka_command),
                                               'seam', 'check', '--root', root, '--local')
        return if status.success?

        detail = error.strip.empty? ? output.strip : error.strip
        raise Error, "upgraded seam check failed: #{detail}"
      end

      def private_upgrade_ref
        return unless File.exist?(File.join(root, '.git'))
        return unless PrivateRecovery.new(root:, assign_identity: false).adoption_paths.empty?

        @options[:ref] || raise(Error, 'Private migration requires --ref SHA from the verified default branch.')
      end

      def shaka_command = File.expand_path('../../../scripts/shaka', __dir__)
    end
  end
end
