# frozen_string_literal: true

require 'open3'
require_relative '../workflow_version'
require_relative '../local_review/path_guard'
require_relative '../configuration/machine_reviewers'
require_relative '../reviewer_selection'
require_relative '../review_coverage'
require_relative 'candidate_tree'
require_relative 'inputs'
require_relative 'result'

module Shaka
  module Evidence
    # Adds content and settings identities to the review runner's result.
    class Review
      def self.start(options, action:)
        return unless options[:settings_ref]

        usage = "See shaka review #{action} --help."
        raise Error, "--repository is required with --settings-ref. #{usage}" unless options[:repository]
        raise Error, "--root is required with --settings-ref. #{usage}" unless options[:root]

        ref = reviewed_ref(options, action)
        root = safe_root(options[:root])
        new(root:, ref:, repository: options[:repository], action:, options:).tap do |capture|
          options.merge!(capture.capture_before)
        end
      end

      def self.safe_root(root)
        return unless root

        directory = File.realpath(root)
        ENV['PATH'] =
          LocalReviewPathGuard.safe_path(ENV.fetch('PATH', ''), candidate_root: directory, drop_candidate: true)
        directory
      end

      def self.reviewed_ref(options, action)
        align_refs!(options) if action == 'run'
        options[:settings_ref]
      end

      def self.align_refs!(options)
        return unless options[:settings_ref]
        if options[:criteria_ref] && options[:criteria_ref] != options[:settings_ref]
          raise Error, 'Review criteria and settings refs must match'
        end

        options[:criteria_ref] ||= options[:settings_ref]
      end

      def initialize(root:, ref:, repository:, action:, options:)
        @root = File.realpath(root)
        @ref = ref
        @repository = repository
        @action = action
        @legacy_report = options[:legacy_report]
        @task_overrides = { 'reviewer' => options[:reviewer],
                            'model' => options[:model], 'effort' => options[:effort] }.compact
      end

      # The model and effort this machine fills in for the reviewer, by the rule the run applies.
      # Evidence checks replay these recorded values instead of reading another machine's list.
      def machine_values(review)
        reviewer = @task_overrides['reviewer']
        # Recovering a legacy report does not resolve a runnable preset or apply machine defaults.
        return {} if legacy_check?(reviewer)

        machine = reviewer && Configuration::MachineReviewers.load(home: Dir.home)
        return {} unless machine

        identity = ReviewerSelection.parse(reviewer)
        model = @task_overrides['model'] || identity['model']
        applied = machine.fill(reviewer_entry(review, reviewer), model:).except(*@task_overrides.keys, *identity.keys)
        applied.transform_keys { |key| "machine_#{key}" }
      end

      def reviewer_entry(review, reviewer)
        entries = Array(review&.fetch('local_review_agents', nil)).grep(Hash)
        ReviewerSelection.configured_entry(entries, reviewer)
      end

      def capture_before
        @candidate_before = CandidateTree.capture(root: @root)
        @dirty_before = dirty?
        config, shared = Inputs.capture(root: @root, ref: @ref, repository: @repository)
        @task_overrides.merge!(machine_values(config.to_h['review']))
        _config, @settings_before, @source_kind, @public_settings =
          Inputs.capture(root: @root, ref: @ref, repository: @repository, task_overrides: @task_overrides)
        ledger_options(config.review, shared)
      end

      def finish(result)
        candidate_after = CandidateTree.capture(root: @root)
        _config, settings_after, source_kind_after = Inputs.capture(root: @root, ref: @ref,
                                                                    repository: @repository,
                                                                    task_overrides: @task_overrides)
        head = result['head']
        commit_tree = Result.commit_tree(@root, head) if head&.match?(Result::SHA)
        changed = candidate_after != @candidate_before || settings_after != @settings_before ||
                  source_kind_after != @source_kind
        result.merge(result_fields(candidate_after, settings_after, commit_tree, changed))
      end

      private

      def legacy_check?(reviewer) = @action == 'check' && (@legacy_report || ReviewerIdentity.legacy?(reviewer))

      # Rounds on one commit share a settings identity and a snapshot of configured coverage.
      def ledger_options(review, shared)
        @review_policy = { ReviewCoverage::KEY => ReviewCoverage.setting(review, ReviewCoverage::KEY),
                           ReviewCoverage::COUNT => ReviewCoverage.count(review) }
        components = shared['components'].except('source')
        { ledger_settings: Configuration::FingerprintCanonical.digest('ledger-settings', components),
          review_policy: @review_policy }
      end

      def result_fields(candidate_after, settings_after, commit_tree, changed)
        { 'public_settings' => @public_settings, 'review_policy' => @review_policy,
          'kind' => 'review', 'tested_tree' => commit_tree,
          'settings' => @settings_before,
          'candidate_tree_before' => @candidate_before, 'candidate_tree_after' => candidate_after,
          'settings_after' => settings_after, 'inputs_changed' => changed,
          'review_provisional' => @dirty_before || @candidate_before != commit_tree,
          'repository' => @repository, 'source_ref' => @ref, 'source_kind' => @source_kind,
          'task_overrides' => @task_overrides,
          'settings_basis' => @action == 'run' ? 'observed_during_review' : 'observed_at_review_check' }
      end

      def dirty?
        output, error, status = Open3.capture3(WorkflowVersion::GIT_ENVIRONMENT, 'git', '-C', @root,
                                               'status', '--porcelain', '-z')
        raise Error, "Cannot inspect review checkout: #{error.strip}" unless status.success?

        !output.empty?
      end
    end
  end
end
