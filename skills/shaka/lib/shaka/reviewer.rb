# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'error'
require_relative 'repository_config'
require_relative 'review_attestation'
require_relative 'reviewer_selection'
require_relative 'review_coverage'
require_relative 'selection_hint'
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
      return help(parser) if @options[:help]
      raise OptionParser::InvalidArgument, parser.to_s unless @arguments.empty?

      puts JSON.pretty_generate(selection)
      0
    end

    private

    def selection
      review = config.review
      inventory = Doctor::CliInventory.new(root:, environment: ENV).call(review)
      result = select_reviewers(review, Doctor::CliInventory.not_set_up(inventory))
      result.merge('considered' => SelectionHint.attach(result, **hint_source),
                   'provider_coverage' => coverage(review, result), **setup(inventory))
    end

    def select_reviewers(review, not_set_up)
      entries = review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS] || []
      candidates = ReviewCoverage.candidates(entries, covered(review))
      selector = ReviewerSelection.new(reviewers: candidates,
                                       implementers: identities(:implementers, required: true),
                                       unavailable: identities(:unavailable), not_set_up:, count: count(review))
      selector.call(coverage: covered(review).any?, preferred: preferences(candidates))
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

    def preferences(candidates)
      identities(:prefer).map do |id|
        entry = ReviewAttestation.entry(candidates, id)
        raise Error, "--prefer needs a candidate with a hint: #{id}" unless entry&.key?('hint')

        ReviewAttestation.reviewer(entry)
      end
    end

    def coverage(review, selection) = ReviewCoverage.coverage(covered(review), selection)

    def covered(review) = ReviewCoverage.setting(review, ReviewCoverage::KEY)

    def identities(key, required: false)
      values = @options.fetch(key, [])
      raise OptionParser::MissingArgument, '--implementer is required' if required && values.empty?

      values.map { |value| ReviewAttestation.parse(value) }
    end

    def resolved_source
      @resolved_source ||= if @options[:ref]
                             Configuration.resolve_source(root:, ref: @options[:ref])
                           else
                             [Configuration.worktree(root:), {}, 'worktree/local']
                           end
    end

    def config = resolved_source.first

    def hint_source
      _config, details, mode = resolved_source
      { mode:, ref: details[:preview_ref] || details[:trusted_ref] || details[:private_source]&.ref }
    end

    def option_parser
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka reviewer --implementer CLI[/MODEL] [options]'
        flags.on('--root DIR', 'Repository root (default: current directory)') { |v| @options[:root] = v }
        flags.on('--ref REF', 'Read policy from this trusted Git commit') { |v| @options[:ref] = v }
        add_identity_options(flags)
        flags.on('--count N', Integer, 'Reviewers to run on the same head (default: 1)') { |v| @options[:count] = v }
        flags.on('-h', '--help', 'Show usage') { @options[:help] = true }
      end
    end

    def add_identity_options(flags)
      flags.on('--implementer ID', 'CLI[/MODEL] that produced part of the change; repeatable') do |v|
        (@options[:implementers] ||= []) << v
      end
      flags.on('--prefer ID', 'Prefer a matching hinted candidate, in order; repeatable') do |v|
        (@options[:prefer] ||= []) << v
      end
      flags.on('--unavailable ID', 'CLI[/MODEL] shown unavailable on evidence; repeatable') do |v|
        (@options[:unavailable] ||= []) << v
      end
    end

    def help(parser)
      puts parser
      0
    end

    def root = File.realpath(@options.fetch(:root, Dir.pwd))
  end
end
