# frozen_string_literal: true

require_relative '../configuration'
require_relative '../configuration/machine_reviewers'
require_relative '../review_prompt'
require_relative '../reviewer_settings'
require_relative 'settings_source'

module Shaka
  # Reads the repository's review instructions from the same trusted commit as its criteria.
  module LocalReviewPromptFile
    include LocalReviewSettingsSource

    private

    # The heading, instructions, and fixed rules; a configured file replaces only the instructions.
    def review_instructions
      text = trusted_prompt_text
      ReviewPrompt.sections({ head:, base: @options[:base], reviewer:, effort: },
                            instructions: text, source: (replacement_label if text))
    end

    def replacement_label
      where = @private_prompt ? ' (individual settings, private)' : "@#{settings_ref}"
      setting, path = @replacement
      "replacement #{path}#{where} (#{setting})"
    end

    # Effective model and effort apply where the task named none; this machine's list fills what
    # the repository entry leaves unset.
    def apply_trusted_settings!
      identity = ReviewerSelection.parse(@options.fetch(:reviewer))
      @configured_reviewer = reviewer_settings(effective_review || {})
      identity.slice('model', 'effort').each { |key, value| @options[key.to_sym] ||= value }
      agent = @configured_reviewer
      apply_repository_settings!(agent) if agent
      apply_hint!(agent)
      apply_machine_fill!(agent)
    end

    def apply_hint!(agent)
      @options[:hint] = agent['hint'] if agent&.key?('hint')
    end

    def apply_machine_fill!(agent)
      machine = Configuration::MachineReviewers.load(home: Dir.home)
      fill = machine&.fill(agent, model: @options[:model]) || {}
      @machine_model = fill['model'] unless @options[:model]
      fill.each { |key, value| @options[key.to_sym] ||= value }
    end

    def apply_repository_settings!(agent)
      schema = RepositoryConfig::ReviewSchema
      label = "review.#{schema::LOCAL_REVIEW_AGENTS}"
      RepositoryConfig::ReviewerEntrySchema.validate_model_settings!(agent, label)
      @options[:model] ||= agent[schema::MODEL]

      return if @options[:effort] || !agent.key?(schema::EFFORT)

      schema.effort_level!(agent[schema::EFFORT], "#{label}.#{schema::EFFORT}")
      @options[:effort] = agent[schema::EFFORT]
    end

    def apply_reviewer_settings!
      apply_trusted_settings!
      validate_model!
      @config_notices = ReviewerSettings.notices(reviewer, model: @options[:model], effort: @options[:effort])
      ReviewerSettings.refuse!(@config_notices)
      @options[:reviewer] = effective_identity
    end

    # Records what was asked for on every outcome; the routed model comes only from native usage.
    def with_requested_model(result)
      result['configured_reviewer'] = ReviewerSelection.identity(@configured_reviewer) if @configured_reviewer
      result['machine_model'] = @machine_model if @machine_model
      ReviewerSettings.attach(result, model: @options[:model], effort: @options[:effort], notices: @config_notices)
    end

    # A task's effort override, or a model or effort change in configuration, runs a different
    # identity: the CLI with the resolved model and effort. The ledger and --unavailable-invocation name
    # the identity that actually ran.
    def effective_identity
      ReviewerSelection.identity('cli' => reviewer_cli, 'model' => @options[:model],
                                 'effort' => @options[:effort])
    end

    def reviewer_cli = ReviewerSelection.parse(@options[:reviewer].to_s)['cli'].downcase

    def trusted_prompt_text
      review = effective_review
      return unless review

      path = configured_prompt_path(review)
      path && configured_prompt(path, "review #{RepositoryConfig::ReviewSchema::PROMPT_FILE}")
    end

    # Individual setup keeps its own instructions in its untracked settings directory. Any other
    # path is read at the settings commit, so a branch cannot supply its own instructions.
    def configured_prompt(path, label)
      @private_prompt = individual_prompt?(path)
      return Configuration.private_prompt(root:, path:, label:) if @private_prompt

      access = { executable: git_executable, capture: method(:capture), resolver: method(:bounded_git) }
      Configuration.prompt_at_commit(root:, ref: settings_ref, path:, git_access: access)
    end

    def individual_prompt?(path)
      @individual_review && Configuration::PrivateInventory.private_path?(root:, path:)
    end

    # Runs the vetted Git under the review timeout, for this module and TrustedPathResolver.
    def bounded_git(*arguments)
      timeout = @options.fetch(:timeout_seconds)
      result = capture_review_git([git_executable, *arguments], stdin_data: nil, timeout:)
      status = result.last
      raise Shaka::Error, "git timed out after #{timeout}s" unless status
      raise Shaka::Error, 'git output drain timed out after 2s' if status.is_a?(LocalReviewProcess::DrainTimeout)

      result
    end

    # A reviewer's own file wins over the repository-wide one.
    def configured_prompt_path(review)
      prompt_file = RepositoryConfig::ReviewSchema::PROMPT_FILE
      agent = @configured_reviewer
      # This path reads the review section without the schema, so the old name must not be ignored.
      RepositoryConfig::ReviewSchema.renamed!(review)
      RepositoryConfig::ReviewSchema.renamed_agent_prompt_files!(review)
      owner, path = agent&.key?(prompt_file) ? ["#{reviewer} ", agent[prompt_file]] : ['review.', review[prompt_file]]
      return if path.nil?
      raise Shaka::Error, "review #{prompt_file} must be a repository path" unless path.is_a?(String)

      @replacement = ["#{owner}#{prompt_file}", path]
      @prompt_source = @replacement.join(' ')
      path
    end

    # The configured entry this run reviews with: the exact identity first, else the same CLI
    # whose unset model the task or machine fill resolves.
    def reviewer_settings(review)
      agents = Array(review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS]).grep(Hash)
      ReviewerSelection.configured_entry(agents, reviewer)
    end

    # Names the instructions the reviewer received, for the published review summary.
    def prompt_source
      return 'Local settings preview (private source)' if @prompt_source && settings_ref != @options[:criteria_ref]
      return 'Individual settings (private source)' if @private_prompt

      @prompt_source || 'Shaka default'
    end
  end
end
