# frozen_string_literal: true

require_relative 'verification'
require_relative '../status'
require_relative '../opening_publication'
require_relative '../required_checks'
require_relative '../publication/feature_guard'
require_relative '../merge_review_comparison'
require_relative '../merge_tree_proof'

module Shaka
  module Evidence
    # Pin policy once. Prefer the local object and read that same commit from GitHub when absent.
    class ValidationPolicy
      def initialize(github)
        @github = github
        @repo = "repos/#{github.repository}"
      end

      attr_reader :ref

      def read(root, ref)
        @ref = ref || @github.branch_tip(@github.api(@repo).fetch('default_branch'))
        raise Error, 'Invalid trusted settings commit.' unless @ref.to_s.match?(Result::SHA)

        local?(root) ? local(root, @ref) : at(@ref)
      rescue Error, ArgumentError, KeyError => e
        raise Error, "Cannot read team validation policy (#{e.message}). Retry with --root and a verified local --ref."
      end

      private

      def local?(root)
        return false unless OpeningCheckout.root(root)

        Configuration.resolve_commit(root:, ref: @ref, label: 'team settings') == @ref
      rescue Error
        false
      end

      def at(sha)
        object = config_blob(sha)
        return {} unless object

        blob = @github.api("#{@repo}/git/blobs/#{object}")
        raise Error, 'Cannot read team settings.' unless blob['encoding'] == 'base64'

        validation_policy(blob.fetch('content').delete("\n").unpack1('m0'))
      end

      def local(root, ref)
        return {} unless Configuration.contract_at_commit?(root:, ref:)

        Configuration::Layout.commit(root:, sha: ref)
        validation_policy(Configuration.read_at_commit(root:, sha: ref))
      end

      def config_blob(sha)
        parts = Configuration::Paths::CONTRACT.split('/')
        parts.each do |name|
          tree = @github.api("#{@repo}/git/trees/#{sha}")
          raise Error, 'Incomplete team settings tree.' unless tree['truncated'] == false

          entry = tree.fetch('tree').find { |item| item['path'] == name }
          return nil unless entry

          sha = object(entry, name == parts.last)
        end
        sha
      end

      # An unreadable advisory preview or review prompt cannot block a team that has not opted in.
      def validation_policy(source)
        RepositoryConfig::DuplicateKeys.check(source, filename: Configuration::Paths::CONTRACT)
        settings = YAML.safe_load(source)
        raise Error, 'Invalid team settings.' unless settings.is_a?(Hash) && settings['merge'].is_a?(Hash)

        merge = settings['merge']
        return {} if Configuration.full_validation?(merge) == false

        RepositoryConfig::MergeSchema.new(merge).validate
        merge
      rescue Psych::Exception => e
        raise Error, "Invalid team settings: #{e.message}"
      end

      def object(entry, file)
        modes = file ? %w[100644 100755] : %w[040000]
        sha = entry.fetch('sha')
        return sha if modes.include?(entry['mode']) && sha.match?(Result::SHA)

        raise Error, 'Team validation settings must be a regular file.'
      end
    end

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

        return hosted!(head, checks) if @options[:equivalent_check]

        RequiredChecks.verify_passing!(current_checks(head)) if @implicit && checks

        return if applicable?(head)

        raise Error, 'Full validation required. Pass --validation-result from validate or --equivalent-check.'
      end

      private

      def required?
        @policy ||= safe_read do
          reader = ValidationPolicy.new(@github)
          reader.read(@root, @ref).tap { @ref = reader.ref }
        end
        Configuration.full_validation?(@policy)
      end

      # Without --ref the Ask snapshot contains only GitHub's checks. Include the team's checks too.
      def current_checks(head)
        snapshot = Status.new(@github, seam_required_checks: required_names, rest_fallback: true).call
        raise Error, 'PR head changed during validation.' unless snapshot['headRefOid'] == head

        snapshot['requiredChecks']
      end

      def safe_read(&) = OpeningPublication.with_safe_path(root: @root, select_gh: false, allow_directory: true, &)

      def applicable?(head)
        prior = @options[:docs_since]
        full?(prior || head) && (!prior || documentation_only?(prior, head))
      end

      def full?(head)
        return false if @paths.empty?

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
        pull = live_pull(head)
        unchanged_workflow!(FeaturePublication.paths(@github, pull))
        fresh = current_checks(head)
        RequiredChecks.verify_passing!(fresh) if checks
        raise Error, 'PR base changed during validation. Retry.' unless same_base?(pull, live_pull(head))
        return if successful?(fresh) && (@implicit || !checks || successful?(checks))

        raise Error, 'Full validation needs a successful required check for this head.'
      end

      def same_base?(first, last) = first['base'].values_at('ref', 'sha') == last['base'].values_at('ref', 'sha')

      def live_pull(head)
        pull = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
        return pull if pull.dig('head', 'sha') == head && pull.dig('base', 'sha').to_s.match?(Result::SHA)

        raise Error, 'Cannot confirm PR head and base for hosted validation.'
      end

      def unchanged_workflow!(paths)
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
        safe_read do
          preview = Configuration::SettingsPreview
          ref = preview.ref(root: @root) if OpeningCheckout.root(@root)
          merge = ref ? preview.load_config(root: @root, ref:).merge : @policy
          merge['required_checks']
        end
      end
    end
  end
end
