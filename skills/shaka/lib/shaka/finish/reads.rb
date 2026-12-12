# frozen_string_literal: true

require 'json'
require 'open3'
require_relative '../branch_head/destination'
require_relative '../error'
require_relative '../finish'
require_relative '../github'
require_relative '../merge_required_labels'
require_relative '../opening_publication'
require_relative '../publication/feature_guard'
require_relative '../task_qa'

module Shaka
  class Finish
    # What a finish plan reads: the live PR, its head's hosted checks, the repository's default branch through gh,
    # and the merge base from the checkout.
    class Reads
      # `runner` takes (argv, stdin_data:) like GitHub's.
      def initialize(repository, runner)
        @repository = repository
        @runner = runner
      end

      def pull(number)
        pull = gh_json(['gh', 'pr', 'view', number.to_s, '--repo', @repository, '--json', FIELDS.join(',')],
                       "#{@repository}##{number}")
        # Later publication commands use the same gh host, so a PR from any other host stops the finish here.
        expected = "https://github.com/#{@repository}/pull/#{number}"
        raise Error, "GitHub returned #{pull['url']}, not #{expected}." unless pull['url'].to_s.casecmp?(expected)

        pull
      end

      # Nil when unreadable, which only makes the fixes report-only; the rest of the plan does not need it.
      def default_branch
        gh_json(['gh', 'repo', 'view', @repository, '--json', 'defaultBranchRef'], "#{@repository}'s default branch")
          .dig('defaultBranchRef', 'name')
      rescue Error, JSON::ParserError
        nil
      end

      # The head's hosted checks, and whether the PR changes Shaka's settings, which `description` refuses: a
      # finish must know before an optional step publishes anything.
      def head_facts(pull)
        github = GitHub.new(@repository, pull['number'], runner: @runner)
        paths = FeaturePublication.paths(github, { 'changed_files' => pull['changedFiles'] })
        [github.rest_checks(pull['headRefOid']), paths.any? { |path| Configuration::FeatureGuard.configuration?(path) }]
      end

      def qa_state(pull, root:, ref:)
        github = GitHub.new(@repository, pull['number'], runner: @runner)
        required = TaskQa.new(github).required?
        return { 'qaRequired' => false } unless required

        { 'qaRequired' => true }.merge(qa_approval(github, pull, root:, ref:))
      rescue Error, SystemCallError => e
        { 'qaRequired' => required, 'requiredLabelsUnavailable' => e.message }.compact
      end

      # Nil when the checkout lacks either commit, so a reread can ask for a fetch instead of guessing.
      def self.merge_base(root, pull)
        heads = pull.values_at('headRefOid', 'baseRefOid')
        return unless heads.all? { |sha| sha.to_s.match?(BranchHead::Destination::SHA) }

        env, git = BranchHead::Destination.runtime(root)
        output, _error, status = Open3.capture3(env, git, '-C', root, 'merge-base', *heads)
        output.strip if status.success?
      rescue Error
        nil
      end

      private

      def qa_approval(github, pull, root:, ref:)
        raise Error, 'Pass --ref with the trusted default-branch commit to verify QA.' unless
          TaskQa::COMMIT.match?(ref.to_s)

        snapshot = github.rest_snapshot
        target = %w[state headRefOid baseRefName]
        unless snapshot.values_at(*target) == pull.values_at(*target)
          raise Error, 'The pull request changed during the QA check. Reread the finish plan.'
        end

        names = qa_approval_names(root, ref)
        MergeRequiredLabels.new(github, names).handoff(snapshot)
      end

      def qa_approval_names(root, ref)
        OpeningPublication.with_safe_path(root:, select_gh: false) do
          seam, _source, kind = Configuration.resolve_source(root:, ref:, allow_missing: true,
                                                             candidate_commands: false)
          TaskQa.approval_names(root:, ref:, hold: MergeHold.for_source(seam, kind))
        end
      end

      def gh_json(argv, what)
        output, error, status = @runner.call(argv, stdin_data: '')
        raise Error, "Cannot read #{what}: #{error.strip}" unless status.success?

        JSON.parse(output)
      end
    end
  end
end
