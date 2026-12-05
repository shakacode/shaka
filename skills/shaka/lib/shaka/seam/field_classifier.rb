# frozen_string_literal: true

require_relative '../configuration/paths'
require_relative '../repository_config/review_schema'
require_relative '../repository_config/schema'
require_relative '../repository_config/post_implementation_schema'
require_relative '../reviewer_selection'

module Shaka
  class Seam
    # Review-key half of seam classification, including renamed keys and collisions.
    module ReviewFields
      REVIEW_KEYS = (%w[required] + RepositoryConfig::ReviewSchema::RENAMED.values +
                     RepositoryConfig::Schema::OPTIONAL_REVIEW_KEYS).uniq.freeze
      PREVIOUS_CI_KEY = 'ci_review_agents'

      private

      def classify_review(value)
        return @blocking << 'review' unless value.is_a?(Hash) && value.keys.all?(String)

        value.each { |key, nested| classify_review_entry(key, nested) }
      end

      def classify_review_entry(source, nested)
        checkpoint = RepositoryConfig::PostImplementationSchema
        return @blocking << checkpoint::MOVED if source == checkpoint::KEY

        key = RepositoryConfig::ReviewSchema::RENAMED.fetch(source, source)
        return @blocking << "review.#{source}" unless REVIEW_KEYS.include?(key)
        return @blocking << collision(source, key) if @established.fetch('review', {}).key?(key)

        error = review_value_error(source, nested)
        return @blocking << error if error

        @retained << "review.#{key}"
        store_review(source, key, review_value(source, nested))
      end

      def review_value_error(source, value)
        return ci_value_block(source) if unacceptable_ci_value?(source, value)
        return unconvertible_reviewer(value) if agents?(source)
        return unless source == 'pace' && !%w[swift thorough].include?(value)

        'review.pace must be swift or thorough'
      end

      def collision(source, key)
        names = [source, @review_sources.fetch(key)]
        previous = names.find { |name| name != key } || source
        "review.#{previous} (collides with review.#{key})"
      end

      # The none-policy cleanup removes the bare field name. A bad value needs a message that stays.
      def ci_value_block(source)
        jobs = RepositoryConfig::ReviewSchema::CI_REVIEW_JOBS
        if source == PREVIOUS_CI_KEY
          return "review.#{source} must be a list of CI job names before moving to review.#{jobs}"
        end
        return "review.#{jobs} must be a list of CI job names" if source == jobs

        "review.#{source}"
      end

      # The current and immediately previous keys are lists. Older check fields are scalars.
      def unacceptable_ci_value?(source, nested)
        jobs = RepositoryConfig::ReviewSchema::CI_REVIEW_JOBS
        return !nested.is_a?(Array) if [jobs, PREVIOUS_CI_KEY].include?(source)

        RepositoryConfig::ReviewSchema::RENAMED[source] == jobs && !nested.is_a?(String)
      end

      def review_value(source, nested)
        return nested == 'thorough' ? 'all' : 'one' if source == 'pace'

        renamed = RepositoryConfig::ReviewSchema::RENAMED[source]
        return [nested] if renamed == RepositoryConfig::ReviewSchema::CI_REVIEW_JOBS && nested.is_a?(String)
        return tool_entries(nested) if agents?(source)

        nested
      end

      def agents?(source)
        agents = RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS
        RepositoryConfig::ReviewSchema::RENAMED.fetch(source, source) == agents
      end

      # Before 2.0 an entry named its tool as model_family beside the tool's provider.
      def pair?(entry) = entry.is_a?(Hash) && ReviewerSelection::IDENTITY.any? { |key| entry.key?(key) }

      def pair_id(entry) = entry.values_at(*ReviewerSelection::IDENTITY).map { |part| part.to_s.downcase }.join('/')

      # A pair no tool runs, or one that disagrees with a tool the entry already names, would need a
      # guess, so the maintainer picks its tool.
      def unconvertible_reviewer(entries)
        Array(entries).each_with_index do |entry, index|
          next unless pair?(entry)

          error = pair_error(entry)
          label = "review.#{RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS}[#{index}]"
          return "#{label} names #{pair_id(entry)}, #{error}" if error
        end
        nil
      end

      def pair_error(entry)
        unless ReviewerSelection::SUPPORTED_REVIEWERS.include?(pair_id(entry))
          return 'which no supported tool runs; ' \
                 "set its tool by hand to one of #{ReviewerSelection::TOOLS.keys.join(', ')}"
        end

        tool = entry[ReviewerSelection::TOOL]
        "which collides with its tool: #{tool}" if tool && tool != pair_tool(entry)
      end

      def pair_tool(entry) = pair_id(entry).split('/').last

      def tool_entries(entries) = entries.is_a?(Array) ? entries.map { |entry| tool_entry(entry) } : entries

      def tool_entry(entry)
        return entry unless pair?(entry)

        { ReviewerSelection::TOOL => pair_tool(entry) }.merge(entry.except(*ReviewerSelection::IDENTITY))
      end

      def store_review(source, key, value)
        @review_sources[key] = source
        @established['review'] ||= {}
        @established['review'][key] = value
      end
    end

    # Moves the earlier location settings onto wip.include_checkout_path.
    module LocationFields
      private

      def location_migration?(key, value)
        key == 'recovery' || (key == 'wip' && value.is_a?(Hash) && value.key?('include_locations'))
      end

      def migrate_location(key, value)
        key == 'recovery' ? migrate_recovery(value) : migrate_include_locations(value)
      end

      def migrate_recovery(value)
        return @blocking << 'recovery' unless value.is_a?(Hash)
        return @blocking << 'recovery (collides with wip)' if @data.key?('wip')
        return retain('wip', {}) if value.empty?

        unless valid_location_setting?(value)
          @blocking << 'recovery must contain one boolean location setting'
          return
        end
        establish_checkout_path(value.values.first)
      end

      def migrate_include_locations(value)
        return @blocking << 'wip.include_locations must be the only boolean wip setting' unless
          value.size == 1 && [true, false].include?(value.values.first)

        establish_checkout_path(value.values.first)
      end

      def establish_checkout_path(value)
        @established['wip'] = { 'include_checkout_path' => value }
        @retained << 'wip.include_checkout_path'
      end

      def valid_location_setting?(value)
        value.size == 1 && (value.keys - %w[workspace_path publish_locations]).empty? &&
          [true, false].include?(value.values.first)
      end
    end

    # Maps predecessor seam keys onto typed destinations without guessing policy.
    class FieldClassifier
      include ReviewFields
      include LocationFields

      MOVED_TO_AGENTS = %w[
        plan review_gate approval_exempt changelog benchmark_labels merge_ledger follow_up_prefix
        writing_style untrusted_contributor_intake secret_redaction_patterns
        trusted_github_actor_boundary compact_terminal_structure_max_lanes merge_submission
        autonomous_merge automation_reviewers hosted_qa_gate
      ].freeze
      MOVED_TO_OPERATIONAL = %w[
        trusted_actions hosted_ci_trigger ci_change_detector ci_parity_environment
      ].freeze
      RETIRED = %w[protection commands coordination_backend].freeze
      RETAINED = (%w[version recovery] + RepositoryConfig::Schema::OPTIONAL).freeze
      MERGE_RETAINED = (%w[preference] + RepositoryConfig::MergeSchema::OPTIONAL).freeze
      MERGE_RETIRED = %w[method release].freeze
      # Migration reads 1.x settings and rereads its own output.
      VERSIONS = [RepositoryConfig::FormatVersion::PREVIOUS, RepositoryConfig::FormatVersion::CURRENT].freeze

      Result = Struct.new(:retained, :moved_to_agents, :moved_to_operational_config, :retired, :blocking,
                          :established, keyword_init: true)

      def initialize(data)
        @data = data
        @retained = []
        @moved_to_agents = []
        @moved_to_operational_config = []
        @retired = []
        @blocking = []
        @established = {}
        @review_sources = {}
      end

      def call
        mapping = @data
        unless mapping.is_a?(Hash) && mapping.keys.all?(String)
          @blocking << Configuration::Paths::CONTRACT
          return result
        end

        mapping.each { |key, value| classify_root(key, value) }
        require_review_and_merge
        result
      end

      private

      def classify_root(key, value)
        return retain(key, value) if RETAINED.include?(key)
        return classify_review(value) if key == 'review'
        return classify_merge(value) if key == 'merge'
        return record(@moved_to_agents, key) if MOVED_TO_AGENTS.include?(key)
        return record(@moved_to_operational_config, key) if MOVED_TO_OPERATIONAL.include?(key)

        RETIRED.include?(key) ? record(@retired, key) : @blocking << key
      end

      def retain(key, value)
        return migrate_location(key, value) if location_migration?(key, value)

        if %w[branches wip].include?(key) && !value.is_a?(Hash)
          @blocking << key
          return
        end
        return @blocking << 'version' if key == 'version' && !VERSIONS.include?(value)

        @retained << key
        @established[key] = value
      end

      def classify_merge(value)
        return @blocking << 'merge' unless value.is_a?(Hash) && value.keys.all?(String)

        value.each do |key, nested|
          next store_merge(key, nested) if MERGE_RETAINED.include?(key)
          next record(@retired, "merge.#{key}") if MERGE_RETIRED.include?(key)

          @blocking << "merge.#{key}"
        end
      end

      def store_merge(key, value)
        record(@retained, "merge.#{key}")
        @established['merge'] ||= {}
        @established['merge'][key] = value
      end

      def require_review_and_merge
        required = @established.dig('review', 'required')
        @blocking << 'review.required' unless required
        check = RepositoryConfig::ReviewSchema::CI_REVIEW_JOBS
        @blocking << "review.#{check}" if required && required != 'none' && !@established.dig('review', check)
        @blocking << 'merge.preference' unless @established.dig('merge', 'preference')
      end

      def record(list, key)
        list << key
      end

      def result
        Result.new(retained: @retained.uniq, moved_to_agents: @moved_to_agents.uniq,
                   moved_to_operational_config: @moved_to_operational_config.uniq, retired: @retired.uniq,
                   blocking: @blocking.uniq, established: @established)
      end
    end
  end
end
