# frozen_string_literal: true

require_relative '../configuration'

module Shaka
  # Selects the one settings source a local review or checkpoint reads.
  module LocalReviewSettingsSource
    private

    def trusted_review
      return @trusted_review if defined?(@trusted_review)

      ref = @options[:criteria_ref]
      @trusted_review = (trusted_review_settings(ref) if ref && trusted_seam?(ref))
    end

    # Repository instructions stay trusted; explicit selection replaces configuration.
    def settings_ref
      return unless @options[:criteria_ref]

      Configuration::SettingsPreview.ref(root:) || @options[:criteria_ref]
    end

    # One source per task: a selected settings PR, else shared settings on the default branch,
    # else complete individual settings. Individual settings never join a shared source.
    def effective_review
      return @effective_review if defined?(@effective_review)

      ref = settings_ref
      @preview_review = ref != @options[:criteria_ref]
      @effective_review = if @preview_review
                            trusted_review_settings(ref)
                          else
                            trusted_review || individual_review
                          end
    end

    def private_reviewer_settings? = @individual_review || @preview_review

    # An explicit override can still name a private model even if the machine applied no fill.
    def private_model(machine, model)
      return unless model

      if review_names_model?(effective_review, model)
        model if private_reviewer_settings?
      elsif machine&.names_model?(model)
        model
      end
    end

    def review_names_model?(review, model)
      entries = review&.[](RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS)
      Array(entries).grep(Hash).any? { |entry| entry['model'] == model }
    end

    # The configured entry this run reviews with: the exact identity first, else the same CLI
    # whose unset model the task or machine fill resolves.
    def reviewer_settings(review)
      key = RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS
      agents = Array(review[key])
      agents.each_with_index do |entry, index|
        next unless entry.is_a?(Hash)

        RepositoryConfig::ReviewerEntrySchema.retired_entry_keys!(entry, "review.#{key}[#{index}]")
      end
      selected = ReviewerSelection.configured_entry(agents.grep(Hash), reviewer)
      validate_reviewer_hint!(selected, agents.index(selected), key) if selected&.key?('hint')
      selected
    end

    def validate_reviewer_hint!(entry, index, key)
      RepositoryConfig::ReviewerEntrySchema.hint!(entry.fetch('hint'), "review.#{key}[#{index}].hint")
    end

    # Reached only without shared settings; a private tree beside shared settings is never complete.
    def individual_review
      ref = @options[:criteria_ref]
      return unless ref

      source = Configuration.private_source(root:, ref:)
      if source.blockers.include?(RepositoryConfig::VERSION_ONE_UPGRADE)
        raise Shaka::Error, RepositoryConfig::VERSION_ONE_UPGRADE
      end
      return unless source.status == 'complete'

      @individual_review = true
      source.candidate_config.review
    end

    # Reads only the review section, so the rest of the seam need not be valid for a review to run;
    # `shaka seam check` validates the whole contract.
    def trusted_review_settings(ref)
      Configuration.review_at_commit(root:, ref:, git: git_executable, capture: method(:capture),
                                     probe: method(:bounded_git))
    end

    # A commit without either configuration keeps the default instructions; invalid sources fail closed.
    def trusted_seam?(ref)
      Configuration.contract_at_commit?(root:, ref:, git: method(:bounded_git))
    end
  end
end
