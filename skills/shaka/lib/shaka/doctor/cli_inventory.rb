# frozen_string_literal: true

require_relative 'check'
require_relative '../local_review/path_guard'
require_relative '../reviewer_selection'
require_relative '../review_coverage'
require_relative '../configuration/machine_reviewers'

module Shaka
  class Doctor
    # Look up supported reviewers without launching them, even before repository setup.
    class CliInventory
      include Check

      SETUP = {
        'codex' => ['codex', 'https://github.com/openai/codex', 'run `codex login`'],
        'claude' => ['claude', 'https://code.claude.com/docs/en/setup', 'run `claude` and sign in'],
        'grok' => ['grok', 'https://docs.x.ai/build/overview', 'run `grok` and sign in'],
        'agy' => ['agy', 'https://antigravity.google/docs/get-started', 'run `agy` and sign in']
      }.freeze

      def initialize(root:, environment:, system: nil)
        @root = root
        @path = environment.fetch('PATH', '')
        @executable = system ? system.executable : method(:executable)
        @api_key_present = !environment.fetch('OPENROUTER_API_KEY', '').b.strip.empty?
        @home = environment['HOME']
      end

      # The machine reviewer list; a malformed file raises, so callers refuse rather than guess.
      def machine = Configuration::MachineReviewers.load(home: @home)

      def call(review, machine: self.machine)
        entries = review ? Array(review['local_review_agents']).grep(Hash) : []
        covered = review ? ReviewCoverage.names(ReviewCoverage.setting(review, ReviewCoverage::KEY)) : []
        configured = entries.to_h { |entry| [ReviewerSelection.identity(entry).downcase, entry] }
        row_identities(entries).map do |identity|
          entry(identity, configured[identity], covered, machine)
        end
      end

      def row_identities(entries)
        clis = entries.map { |entry| entry['cli'].to_s.strip.downcase }
        configured_identities(entries) | (SETUP.keys - clis)
      end

      def configured_identities(entries)
        entries.map { |entry| ReviewerSelection.identity(entry).downcase }
      end

      # Notices cover the reviewers this machine needs: without a machine list, those selection can
      # pick on its own; with one, those it lists plus every covered provider.
      def self.setup_notices(entries)
        entries.select { |entry| entry[:configured] && entry[:noticed] && !entry[:installed] }.map do |entry|
          { 'reviewer' => entry.fetch(:identity),
            'summary' => "This repository configures #{entry.fetch(:identity)} reviews, but local setup is incomplete.",
            'guidance' => entry[:guidance] || 'Ask the repository maintainer which supported reviewer to configure.' }
        end
      end

      # Configured reviewers this machine definitely lacks. A lookup that could not be checked is
      # left to the review run, which reports its own failure.
      def self.not_set_up(entries)
        entries.select { |entry| entry[:configured] && !entry[:installed] && !entry[:unchecked] }.map do |entry|
          ReviewerSelection.parse(entry.fetch(:identity))
        end
      end

      private

      def executable(name, path, root)
        LocalReviewPathGuard.safe_executable(path, name, root)
      end

      # With provider_coverage, a configured entry from a model provider it does not name runs only
      # when a task names it.
      def entry(identity, configured, covered, machine)
        provider = ReviewerSelection.company_of(identity)
        optional = !configured.nil? && !covered.empty? && !covered.include?(provider)
        noticed = noticed?(machine, identity, configured, covered.include?(provider), optional)
        result = { identity:, provider:, configured: !configured.nil?, optional:, noticed:,
                   effective_identity: effective_identity(identity, configured, machine) }
        result.merge(lookup(identity, role(result)))
      end

      def effective_identity(identity, entry, machine)
        return identity unless entry

        filled = machine ? entry.merge(machine.fill(entry)) : entry
        ReviewerIdentity.invocation_key(filled)
      end

      def noticed?(machine, identity, configured, covered, optional)
        return !optional unless machine
        return true if covered
        return machine.covers_cli?(cli_of(identity)) unless configured

        machine.covers?(configured)
      end

      def cli_of(identity) = ReviewerSelection.parse(identity)['cli'].downcase

      def role(entry)
        return 'optional' unless entry[:configured]

        entry[:optional] ? 'optional: runs only when a task names it' : 'configured'
      end

      def lookup(identity, role)
        return openrouter(identity, role) if cli_of(identity) == 'openrouter'

        cli = cli_of(identity)
        return { installed: false, summary: "#{identity}: no supported CLI adapter." } unless SETUP.key?(cli)

        cli_lookup(identity, cli, role)
      end

      def cli_lookup(identity, cli, role)
        command, url, sign_in = SETUP.fetch(cli)
        path = @executable.call(command, @path, @root)
        state = path ? "on PATH#{" at #{path}" if path.is_a?(String)}" : 'missing from PATH'
        { installed: !path.nil? && path != false, summary: "#{identity}: #{command} #{state} (#{role}).",
          guidance: path ? nil : "Install #{command}: #{url}; then #{sign_in}." }
      rescue Shaka::Error, SystemCallError => e
        { installed: false, summary: "#{identity}: #{command} not checked: #{first_line(e.message)}",
          guidance: "Repair the #{command} PATH entry, then rerun `shaka doctor`.", unchecked: true }
      end

      def openrouter(identity, role)
        state = @api_key_present ? 'present; API access unverified' : 'missing'
        { installed: @api_key_present, summary: "#{identity}: OPENROUTER_API_KEY #{state} (#{role}).",
          guidance: (@api_key_present ? nil : 'Set OPENROUTER_API_KEY for the opt-in DeepSeek API reviewer.') }
      end
    end
  end
end
