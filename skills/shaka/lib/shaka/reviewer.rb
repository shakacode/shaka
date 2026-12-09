# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'error'
require_relative 'repository_config'
require_relative 'reviewer_selection'
require_relative 'review_coverage'
require_relative 'configuration'
require_relative 'doctor/cli_inventory'
require_relative 'local_review/launch_block'

module Shaka
  # Answers which listed reviewers satisfy the alternate-review gate for one change.
  class Reviewer
    def self.run(arguments)
      new(arguments).run
    rescue OptionParser::ParseError, SystemCallError, Shaka::Error => e
      warn "shaka: #{e.message}"
      1
    end

    def initialize(arguments)
      @arguments = arguments.dup
      @options = {}
    end

    def run
      parser = option_parser
      parser.parse!(@arguments)
      return 0.tap { puts parser } if @options[:help]
      raise OptionParser::InvalidArgument, parser.to_s unless @arguments.empty?

      puts JSON.pretty_generate(selection)
      0
    end

    private

    def selection
      review = config.review
      source = Doctor::CliInventory.new(root:, environment: ENV)
      machine = source.machine
      inventory = source.call(review, machine:)
      unavailable = identities(:unavailable)
      not_set_up = Doctor::CliInventory.not_set_up(inventory)
      result = select_reviewers(review, unavailable, not_set_up, machine)
      result.merge('provider_coverage' => coverage(review, result), **setup(inventory))
    end

    def select_reviewers(review, unavailable, not_set_up, machine)
      entries = review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS] || []
      keys = ReviewCoverage.effective_keys(entries, machine)
      invocations = failed_invocations
      excluded_presets = ReviewCoverage.unavailable_aliases(entries, unavailable, keys, invocations,
                                                            failed_presets: identities(:unavailable_preset))
      requested = count(review)
      selector = ReviewerSelection.new(reviewers: entries, implementers: identities(:implementer, required: true),
                                       unavailable:, not_set_up:, count: requested)
      with_shortfall(selector.call(eligible: candidates(review, entries, excluded_presets + not_set_up, keys),
                                   unavailable_invocations: invocations, excluded_presets:), requested)
    end

    def with_shortfall(result, requested)
      shortfall = requested - result.fetch('reviewers').size
      result['review_count_shortfall'] = shortfall if shortfall.positive?
      result
    end

    def setup(inventory)
      blocked = LocalReviewLaunchBlock.none_launchable?(inventory) ? LocalReviewLaunchBlock.fields('SHA') : {}
      { 'setup_notices' => Doctor::CliInventory.setup_notices(inventory), **blocked }
    end

    # A task's --count wins unless coverage sets one reviewer per listed provider.
    def count(review)
      return ReviewCoverage.count(review) unless @options.key?(:count)
      raise OptionParser::InvalidArgument, "--count does not apply while review.#{ReviewCoverage::KEY} is set" unless
        ReviewCoverage.names(covered(review)).empty?

      @options[:count]
    end

    def candidates(review, entries, skipped, keys)
      usable = ->(entry) { skipped.none? { |other| ReviewerIdentity.excluded?(other, entry, entries) } }
      distinct_candidates(ReviewCoverage.candidates(entries, covered(review), usable), usable, keys)
    end

    def distinct_candidates(entries, usable, keys)
      attempts = Set.new
      entries.select do |entry|
        !usable.call(entry) || attempts.add?(keys.fetch(entry))
      end
    end

    def coverage(review, selection) = ReviewCoverage.coverage(covered(review), selection)

    def covered(review) = ReviewCoverage.setting(review, ReviewCoverage::KEY)

    def identities(key, required: false)
      values = @options.fetch(key, [])
      raise OptionParser::MissingArgument, '--implementer is required' if required && values.empty?

      values.map { |value| ReviewerSelection.parse(value) }
    end

    def config
      return Configuration.worktree(root:) unless @options[:ref]

      Configuration.resolve_source(root:, ref: @options[:ref]).first
    end

    def option_parser
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka reviewer --implementer CLI[/MODEL][#EFFORT] [options]'
        flags.on('--root DIR', 'Repository root (default: current directory)') { |v| @options[:root] = v }
        flags.on('--ref REF', 'Read policy from this trusted Git commit') { |v| @options[:ref] = v }
        add_identity_options(flags)
        flags.on('--count N', Integer, 'Reviewers to run on the same head (default: 1)') { |v| @options[:count] = v }
        flags.on('-h', '--help', 'Show usage') { @options[:help] = true }
      end
    end

    def add_identity_options(flags)
      { implementer: 'CLI[/MODEL][#EFFORT] that produced part of the change',
        unavailable: 'Reviewer or contributor shown unavailable on evidence',
        unavailable_preset: 'Configured preset from a failed launch',
        unavailable_invocation: 'Exact reviewer from the failed launch, including task overrides' }.each do |key, help|
        flags.on("--#{key.to_s.tr('_', '-')} ID", "#{help}; repeatable") { |value| (@options[key] ||= []) << value }
      end
    end

    def failed_invocations = identities(:unavailable_invocation).map { |entry| ReviewerIdentity.invocation_key(entry) }

    def root = File.realpath(@options.fetch(:root, Dir.pwd))
  end
end
