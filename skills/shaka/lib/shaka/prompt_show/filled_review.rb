# frozen_string_literal: true

require 'securerandom'
require_relative '../local_review/runner'

module Shaka
  module PromptShow
    # The complete code review prompt for a reviewer Shaka will not launch, such as a fresh host chat.
    # Everything but the source paragraph is what `review run` sends. Nothing is launched and no ledger changes.
    class FilledReview < LocalReviewRunner
      ONLY = { description_file: '--description-file', ledger: '--ledger', effort: '--effort' }.freeze
      OVERRIDE = '--allow-excluded-paths'
      COUNCIL = '--council'
      REQUIRED = { criteria_ref: '--ref', head: '--head', base: '--base', reviewer: '--reviewer' }.freeze

      def self.add_flags(flags, options)
        flags.on('--filled', 'Print the whole prompt for a reviewer Shaka will not launch') { options[:filled] = true }
        ONLY.each { |key, flag| flags.on("#{flag} VALUE", 'Only with --filled') { |value| options[key] = value } }
        flags.on(COUNCIL, 'Only with --ledger: refuse a commit whose reports it could not record') do
          options[:council] = true
        end
        flags.on(OVERRIDE, 'Only with --filled, once the user accepts that the reviewer can read them') do
          options[:allow_excluded_paths] = true
        end
      end

      def self.validate!(name, options)
        return refuse_filled_only!(options) unless options[:filled]
        raise OptionParser::InvalidArgument, '--filled works only with prompt show review' unless name == 'review'

        missing = REQUIRED.find { |key, _flag| options[key].to_s.strip.empty? }
        raise OptionParser::MissingArgument, "#{missing.last} is required with --filled" if missing
        raise OptionParser::InvalidArgument, "#{COUNCIL} requires --ledger" if options[:council] && !options[:ledger]
      end

      def self.refuse_filled_only!(options)
        extra = ONLY.merge(allow_excluded_paths: OVERRIDE, council: COUNCIL).find { |key, _flag| options.key?(key) }
        raise OptionParser::InvalidArgument, "#{extra.last} requires --filled" if extra
      end
      private_class_method :refuse_filled_only!

      # The exact text to give the reviewer.
      def text = PromptSection.join(sections)

      # What a published review round records about this prompt, plus where each section came from. The text stays
      # out, because a diff need not be UTF-8 and JSON must be.
      def document
        sources = sections.map(&:source)
        { 'prompt' => 'review', 'filled' => true, 'head' => head, 'base' => @options[:base],
          'reviewer' => reviewer_identity.to_h, 'effort' => effort, 'settings_ref' => settings_ref,
          'settings_preview' => !preview_ref.nil?, 'prompt_source' => prompt_source,
          'criteria_ref' => (@options[:criteria_ref] if @criteria_supplied), 'sources' => sources }.compact
      end

      private

      def sections
        @sections ||= begin
          validate_path!
          validate_commits!
          choose_reviewer!
          refuse_exclusions!
          read_ledger
          prompt_sections(SecureRandom.hex(16))
        end
      end

      def choose_reviewer!
        select_reviewer!(@options.fetch(:reviewer))
        apply_trusted_settings!
        RepositoryConfig::ReviewSchema.effort_level!(@options[:effort], '--effort') if @options[:effort]
      end

      # The reviewer attests to this commit later, so neither a name that can move nor a tag object's SHA will do.
      def validate_commits!
        { head: '--head', base: '--base', criteria_ref: '--ref' }.each do |key, flag|
          value = @options[key]
          next if value.match?(LocalReviewEvidence::SHA) && commit?(value)

          raise Error, "#{flag} must be a full commit SHA with --filled"
        end
      end

      def commit?(sha)
        capture(git_executable, '-C', root, 'rev-parse', '--verify', '--quiet', "#{sha}^{commit}").strip == sha
      rescue LocalReviewPathGuard::CommandFailed
        false
      end

      # Shaka cannot keep files from a reviewer that has its own checkout, so the user decides. Their contents stay
      # out of the prompt either way.
      def refuse_exclusions!
        refuse_individual_exclusions!
        return unless exclusions?
        return refuse_moved_content! if @options[:allow_excluded_paths]

        raise Error, "#{LocalReviewExclusions::LABEL} is set, and a reviewer Shaka does not launch could read " \
                     "those files from its own checkout. Use `shaka review run`, or pass #{OVERRIDE} if the user " \
                     'accepts that.'
      end

      # Reads earlier findings without starting a round, so the ledger's lock, budget, and rounds stay untouched.
      def read_ledger
        path = @options[:ledger]
        return unless path
        raise Error, "--ledger #{path} does not exist" unless File.file?(path)

        @ledger = LocalReviewLedger.new(path, root:)
        check_earlier_rounds!
        check_council! if @options[:council]
      rescue JSON::ParserError
        raise Error, "--ledger #{path} is not valid JSON"
      end

      # Refuses now what `review check --ledger` would refuse after the delegates ran.
      def check_council!
        limit = RepositoryConfig::ReviewLimit.from(effective_review || {})
        @ledger.check_host_start!(base: @options[:base], head:, reviewer: reviewer_identity.to_h, max_rounds: limit)
      end

      # `review run` checks each round as it is added; a rounds file may never have been checked. So every commit
      # the prompt's history names must be in this change, or another branch's findings could pass as its own.
      def check_earlier_rounds!
        @ledger.check_earlier_rounds!(base: @options[:base], head:)
        check_history! if @ledger.last_head
        fixes = @ledger.prior_findings.select(&:fixed?).map(&:commit)
        [*@ledger.rounds.map { |round| round['head'] }, *fixes].uniq.each { |commit| contains!(commit, head) }
      end

      # The caller's checkout and a launched CLI's export are both places this reviewer may not have.
      def checkout_reference = ''

      def source_lookup_instruction = git_lookup_instruction
    end
  end
end
