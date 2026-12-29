# frozen_string_literal: true

require_relative 'verification'
require_relative 'base_freshness'
require_relative '../status'
require_relative '../opening_publication'
require_relative '../required_checks'
require_relative '../pull_changed_files'
require_relative '../merge_review_comparison'
require_relative '../merge_tree_proof'

module Shaka
  module Evidence
    # The agent establishes workflow equivalence and documentation scope. Check the facts those judgments rely on.
    class FinalValidation
      def self.flags(flags, options)
        flags.on('--equivalent-check NAME', 'Required check verified to run full validation') do |name|
          options[:equivalent_check] = name
        end
        flags.on('--docs-since SHA', 'Prior validated revision for a documentation-only update') do |sha|
          options[:docs_since] = sha
        end
      end

      def self.checkpoint_flags(flags, options)
        self.flags(flags, options)
        flags.on('--validation-result PATH') { |path| (options[:validation] ||= []) << path }
      end

      def initialize(github, options, ref:)
        @github = github
        @options = options
        @root = File.expand_path(options[:root] || Dir.pwd)
        @ref = ref
        @implicit = ref.nil?
        @paths = Array(options[:validation]).map { |path| File.expand_path(path) }
      end

      def verify!(head, checks = nil)
        return unless required?

        checks = handoff_checks(head) if @implicit && checks
        return hosted!(head, checks) if @options[:equivalent_check]

        return if applicable?(head)

        raise Error, 'Full validation required. Pass --validation-result from validate or --equivalent-check.'
      end

      private

      def required?
        @ref ||= safe_read { live_ref }
        raise Error, 'Readiness requires --ref with a trusted SHA.' unless @ref.to_s.match?(Result::SHA)

        safe_read { Configuration.team_full_validation?(root: @root, ref: @ref) }
      end

      def live_ref
        branch = @github.api("repos/#{@github.repository}").fetch('default_branch')
        sha = @github.branch_tip(branch)
        begin
          Configuration.resolve_commit(root: @root, ref: sha, label: 'default branch')
        rescue Error
          BaseFreshness.check(root: @root, base: branch)
          sha
        end
      end

      # Without --ref the Ask snapshot contains only GitHub's checks. Include the team's checks too.
      def handoff_checks(head)
        snapshot = Status.new(@github, seam_required_checks: required_names, rest_fallback: true).call
        raise Error, 'PR head changed during validation.' unless snapshot['headRefOid'] == head

        snapshot['requiredChecks'].tap { |rows| RequiredChecks.verify_passing!(rows) }
      end

      def safe_read(&) = OpeningPublication.with_safe_path(root: @root, select_gh: false, &)

      def applicable?(head)
        prior = @options[:docs_since]
        full?(prior || head) && (!prior || documentation_only?(prior, head))
      end

      def full?(head)
        safe_read do
          Verification.new(root: @root, ref: @ref, repository: @github.repository, head:,
                           paths: { validation: @paths }).full_validation?
        end
      end

      def documentation_only?(prior, head)
        pull = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
        return false unless pull.dig('head', 'sha') == head
        return false unless pull.dig('head', 'repo', 'full_name').to_s.casecmp?(@github.repository)

        safe_read do
          proof = MergeTreeProof.new(@root) { |path| MergeReviewComparison.prose?(path) }
          MergeReviewComparison.new(@github, head:, base: pull.dig('base', 'sha'), proof:).match(prior, [])
        end
      end

      def hosted!(head, checks)
        unchanged_workflow!(head)
        checks ||= RequiredChecks.new(@github, seam_names: required_names).call['checks']
        return if successful?(checks) && @github.state_snapshot['headRefOid'] == head

        raise Error, 'Full validation needs a successful required check for this head.'
      end

      def unchanged_workflow!(head)
        paths = PullChangedFiles.new.paths(@github, head)
        if paths.include?(Configuration::Paths::REQUIRED_COMMANDS.fetch('validate')) ||
           paths.any? { |path| path.start_with?('.github/workflows/') }
          raise Error, 'Full validation must run locally after a workflow or validation script change.'
        end
      end

      def successful?(checks)
        rows = Array(checks).grep(Hash).select { |row| row['name'] == @options[:equivalent_check] }
        rows.one? && rows.first['state'] == 'SUCCESS' && RequiredChecks.passing?(rows.first)
      end

      def required_names
        config, = safe_read { Configuration.resolve_source(root: @root, ref: @ref) }
        config.merge['required_checks']
      end
    end
  end
end
