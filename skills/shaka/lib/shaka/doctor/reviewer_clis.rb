# frozen_string_literal: true

require_relative 'check'
require_relative '../configuration'
require_relative 'cli_inventory'
require_relative '../review_coverage'

module Shaka
  class Doctor
    # Presence on PATH is evidence of an installed CLI, not of authentication or quota.
    class ReviewerClis
      include Check

      PROVIDERS = { 'codex' => 'openai', 'claude-code' => 'anthropic', 'antigravity' => 'google' }.freeze
      GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/settings.md#add-a-second-reviewer'

      def initialize(root:, host:, environment:, system:, probe_reviewers: false)
        @root = root
        @probe_reviewers = probe_reviewers
        @provider = PROVIDERS[host]
        @inventory = CliInventory.new(root:, environment:, system:)
      end

      def call(seam)
        report(seam[:status] == 'failed' ? nil : Configuration.worktree(root: @root).review)
      rescue Shaka::Error, SystemCallError
        report(nil)
      end

      private

      def report(review)
        machine, machine_error = machine_list
        entries = @inventory.call(review, machine:)
        warnings = readiness(entries, review) + machine_error
        summary = summary_lines(entries, review, machine_lines(machine, entries, review) + warnings)
        check('Reviewer CLIs', warnings.empty? ? 'healthy' : 'degraded', summary.join("\n    "),
              guidance: guidance(entries, warnings))
      end

      def summary_lines(entries, review, notes)
        lines = entries.map { |entry| entry.fetch(:summary) } + notes
        lines << 'No local reviewers configured; fresh host review remains available.' if
          review && entries.none? { |entry| entry[:configured] }
        lines << launch_summary
      end

      # A malformed list is a warning here; review runs refuse to start until it is fixed.
      def machine_list
        [@inventory.machine, []]
      rescue Shaka::Error => e
        [nil, ["#{e.message}; local reviews refuse to start until it is fixed."]]
      end

      # One list serves every repository, so an entry this one does not configure is informational.
      # A fill the repository already sets, or a model or effort spelling Shaka does not know,
      # is named too: the machine list changes what runs, so a stale entry misleads.
      def machine_lines(machine, entries, review)
        return [] unless machine

        configured = entries.select { |entry| entry[:configured] }.map { |entry| entry.fetch(:identity) }
        repository_entries = Array(review&.fetch('local_review_agents', nil)).grep(Hash)
        [machine_header(machine)] + machine.machine_entries.flat_map do |entry|
          machine_line(machine, entry, configured, repository_entries)
        end
      end

      def machine_header(machine)
        listed = machine.identities.empty? ? 'none listed' : machine.identities.join(', ')
        "Machine reviewers: #{listed} expected on this machine (#{machine.path})."
      end

      def machine_line(machine, entry, configured, repository_entries)
        identity = Shaka::ReviewerSelection.identity(entry)
        return ["#{identity} in the machine reviewer list is not configured by this repository."] unless
          configured.include?(identity)
        return [fills_nothing_line(identity)] if machine.fills_nothing?(entry, repository_entries)

        machine.spelling_notices(entry).map do |notice|
          "#{identity} in the machine reviewer list: #{notice.fetch('summary')}"
        end
      end

      def fills_nothing_line(identity)
        "#{identity} in the machine reviewer list fills nothing: the repository already sets " \
          'its model and effort. Remove the fills or the entry.'
      end

      def launch_summary
        return 'CLI presence does not establish sign-in, quota, or model access; see the availability probe.' if
          @probe_reviewers

        'Sign-in, quota, and CLI compatibility are unverified; no reviewer was launched.'
      end

      def readiness(entries, review)
        return ['Repository configuration unavailable; reviewer readiness is not assessed.'] unless review

        configured = entries.select { |entry| entry[:configured] }
        lines = warnings(configured, review)
        lines.concat(CliInventory.setup_notices(configured).map { |notice| notice.fetch('summary') })
        lines << 'Some CLI lookups could not be checked.' if entries.any? { |entry| entry[:unchecked] }
        lines
      end

      # Coverage names the providers that must review, so a count of other providers does not satisfy it.
      def shortfall(available, review)
        count = ReviewCoverage.count(review)
        presets = available.map { |entry| entry.fetch(:effective_identity) }.uniq.size
        return [] unless presets < count

        ["#{presets} reviewer preset#{'s' unless presets == 1} available; #{count} reviewers requested."]
      end

      def covered_shortfall(providers, review)
        (covered(review) - providers.map(&:downcase)).map do |name|
          "No configured reviewer is installed for covered provider #{name}."
        end
      end

      def covered(review) = ReviewCoverage.names(ReviewCoverage.setting(review, ReviewCoverage::KEY))

      def guidance(entries, warnings)
        lines = entries.filter_map { |entry| entry[:guidance] }
        lines << "Reviewer setup: #{GUIDE}" unless warnings.empty?
        lines << 'Configured reviewer setup is recommended; other providers are optional.' unless lines.empty?
        lines.empty? ? nil : lines.join("\n    ")
      end

      # Without configured reviewers a fresh host review is healthy, unless coverage names providers.
      def warnings(entries, review)
        return covered_shortfall([], review) if entries.empty?

        available = entries.select { |entry| entry[:installed] }
        providers = available.map { |entry| entry[:provider] }.uniq
        lines = covered(review).empty? ? shortfall(available, review) : covered_shortfall(providers, review)
        if providers == [@provider]
          lines << "Only the current host's provider (#{@provider}) is available; no different-provider CLI was found."
        end
        lines
      end
    end
  end
end
