# frozen_string_literal: true

require_relative 'verification'
require_relative '../required_checks'
require_relative '../pull_changed_files'
require_relative '../merge_review_comparison'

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

      def self.checkpoint!(github, options, result)
        ref = options[:criteria_ref] || result['settings_ref']
        ref = legacy_ref(options) unless ref.to_s.match?(Result::SHA) || result['settings_ref']
        self.for(github, options, ref:)&.verify!(result.fetch('head')) if ref
      end

      # Older reports lack a pinned settings ref. Their optional preview can run outside a checkout.
      def self.legacy_ref(options)
        root = options[:root] || Dir.pwd
        ref = options[:criteria_ref] || Configuration.default_ref(root:)
        Configuration.resolve_commit(root:, ref:, label: 'checkpoint settings')
      rescue Error
        nil
      end

      def self.checkpoint_flags(flags, options)
        self.flags(flags, options)
        flags.on('--validation-result PATH') { |path| options[:validation] = [path] }
      end

      def self.for(github, options, ref:)
        root = options[:root] || Dir.pwd
        new(github, options, root:, ref:) if Configuration.team_full_validation?(root:, ref:)
      end

      def initialize(github, options, root:, ref:)
        @github = github
        @options = options
        @root = root
        @ref = ref
      end

      def verify!(head, checks = nil)
        return hosted!(head, checks) if @options[:equivalent_check]

        prior = @options[:docs_since]
        verification = Verification.new(root: @root, ref: @ref, repository: @github.repository,
                                        head: prior || head, paths: @options)
        return if verification.full_validation? && (!prior || documentation_only?(prior, head))

        raise Error, 'Full validation required. Pass --validation-result from validate or --equivalent-check.'
      end

      private

      def documentation_only?(prior, head)
        pull = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
        pull.dig('head', 'sha') == head && pull.dig('head', 'repo', 'full_name').to_s.casecmp?(@github.repository) &&
          MergeReviewComparison.new(@github, head:).match(prior, [])
      end

      def hosted!(head, checks)
        unchanged_workflow!(head)
        checks ||= RequiredChecks.new(@github, seam_names: required_names).call['checks']
        return if successful?(checks) && @github.snapshot['headRefOid'] == head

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
        config, = Configuration.resolve_source(root: @root, ref: @ref)
        config.merge['required_checks']
      end
    end
  end
end
