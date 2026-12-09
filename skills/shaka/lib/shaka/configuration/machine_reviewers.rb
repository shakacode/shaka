# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../reviewer_selection'
require_relative '../reviewer_settings'
require_relative '../repository_config/review_schema'
require_relative 'paths'

module Shaka
  module Configuration
    # The reviewers one machine expects to run, from ~/.agents/shaka/local-reviewers.yml. It
    # narrows setup notices and fills a model or effort the repository leaves unset; it never adds
    # a reviewer.
    class MachineReviewers
      # Version 1 named the CLI `model_family` and its company `provider`.
      RETIRED_KEYS = %w[provider model_family].freeze
      KEYS = %w[cli model effort].freeze
      FILLS = %w[model effort].freeze

      # Nil when the file is absent, no home is known, or Paths ignores this home for test isolation.
      def self.load(home:)
        return if home.nil? || home.empty? || Paths.ignored_machine_reviewers_home?(home)

        path = File.join(home, Paths::MACHINE_REVIEWERS)
        return unless File.exist?(path)

        new(path, read(path).each_with_index.map { |entry, index| entry!(entry, "#{path} reviewers[#{index}]") })
      end

      def self.read(path)
        data = YAML.safe_load_file(path)
        raise Error, "#{path} must set version: 1" unless data.is_a?(Hash) && data['version'] == 1
        raise Error, "#{path} reviewers must be a list" unless data['reviewers'].is_a?(Array)

        data['reviewers']
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message.lines.first.strip}"
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
      end

      def self.entry!(entry, label)
        raise Error, "#{label} must be a mapping" unless entry.is_a?(Hash)

        retired_entry_keys!(entry, label)
        unknown = entry.keys - KEYS
        raise Error, "#{label} has unknown key #{unknown.first}" unless unknown.empty?

        identity!(entry, label)
        settings!(entry, label)
        entry.merge('cli' => entry.fetch('cli').strip.downcase)
      end

      def self.retired_entry_keys!(entry, label)
        retired = RETIRED_KEYS & entry.keys
        return if retired.empty?

        raise Error, "#{label} uses version 1 keys #{retired.join(' and ')}; replace them with `cli`, " \
                     "naming the reviewer CLI (#{ReviewerSelection::CLIS.join(', ')}), and keep `model` " \
                     'and `effort` as fills where the repository leaves them unset'
      end

      def self.identity!(entry, label)
        cli = entry['cli']
        return if cli.is_a?(String) && ReviewerSelection::CLIS.include?(cli.strip.downcase)

        raise Error, "#{label} cli must be a supported CLI: #{ReviewerSelection::CLIS.join(', ')}"
      end

      # The same checks the repository's reviewer entries get.
      def self.settings!(entry, label)
        schema = RepositoryConfig::ReviewSchema
        schema.model_name!(entry['model'], "#{label} model") if entry.key?('model')
        schema.effort_level!(entry['effort'], "#{label} effort") if entry.key?('effort')
      end

      attr_reader :path

      def initialize(path, entries)
        @path = path
        @entries = entries.to_h { |entry| [ReviewerIdentity.invocation_key(entry, effort: nil), entry] }
        raise Error, "#{path} lists a reviewer more than once" unless @entries.size == entries.size
      end

      def identities = machine_entries.map { |entry| identity(entry) }

      # The machine entries as listed, for doctor reporting.
      def machine_entries = @entries.values

      def names_model?(model) = model && @entries.each_value.any? { |entry| entry['model'] == model }

      # Whether any machine entry matches this repository entry: on CLI, and on model when the
      # repository names one.
      def covers?(repository_entry)
        return false unless repository_entry.is_a?(Hash)

        @entries.each_value.any? { |machine_entry| matches_entry?(machine_entry, repository_entry) }
      end

      # Whether the machine list names this CLI at all.
      def covers_cli?(cli)
        @entries.each_value.any? do |machine_entry|
          machine_entry['cli'].to_s.strip.downcase == cli.to_s.strip.downcase
        end
      end

      # The entries with this machine's fills applied, for the model and effort a run would use.
      def fill_all(entries) = entries.map { |entry| entry.merge(fill(entry)) }

      # Prefer a matching CLI and model, with a model-free entry as a CLI-wide fallback. The
      # machine values a repository entry leaves unset; the repository's own values win, and a
      # reviewer the repository does not list gets none.
      def fill(repository_entry, model = nil)
        return {} unless repository_entry

        repository_entry = repository_entry.merge('model' => model) if model
        match(repository_entry)&.slice(*FILLS)&.reject { |key, _| repository_entry.key?(key) } || {}
      end

      # Whether this machine entry changes any repository entry: it names a fill, matches one,
      # but every fill it names is already set there, so it overrides nothing. A bare entry only
      # marks the reviewer expected on this machine, so it never fills nothing.
      def fills_nothing?(machine_entry, repository_entries)
        return false unless machine_entry.keys.intersect?(FILLS)

        matched = Array(repository_entries).grep(Hash).select { |entry| matches_entry?(machine_entry, entry) }
        matched.any? && matched.all? { |entry| fill_for(machine_entry, entry).empty? }
      end

      def matches_entry?(machine_entry, repository_entry)
        same_cli?(machine_entry, repository_entry) && same_model?(machine_entry, repository_entry)
      end

      # The catalog notices for this machine entry's fills, such as an unknown model spelling.
      def spelling_notices(machine_entry)
        cli = machine_entry['cli'].to_s.strip.downcase
        ReviewerSettings.notices(cli, model: machine_entry['model'], effort: machine_entry['effort'])
      end

      private

      def match(repository_entry)
        matches = @entries.each_value.select { |machine_entry| matches_entry?(machine_entry, repository_entry) }
        model = repository_entry['model']
        return matches.first unless model

        matches.find { |entry| entry['model'] } || matches.first
      end

      def same_cli?(machine_entry, repository_entry)
        machine_entry['cli'].to_s.strip.downcase == repository_entry['cli'].to_s.strip.downcase
      end

      def same_model?(machine_entry, repository_entry)
        model = repository_entry['model']
        model.nil? || !machine_entry.key?('model') || machine_entry['model'] == model
      end

      def fill_for(machine_entry, repository_entry)
        machine_entry.slice(*FILLS).reject { |key, _| repository_entry.key?(key) }
      end

      def identity(entry) = ReviewerIdentity.invocation_key(entry)
    end
  end
end
