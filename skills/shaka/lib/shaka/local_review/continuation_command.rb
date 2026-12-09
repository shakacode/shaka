# frozen_string_literal: true

module Shaka
  # Reads the continuation packet or records the agent's decision.
  module LocalReviewContinuationCommand
    private

    def continuation(parser)
      raise OptionParser::InvalidArgument, parser.to_s unless continuation_arguments?

      result = LocalReviewLedger.new(@options[:ledger]).continuation(
        head: @options[:head], reviewers: @options[:reviewers], decision: @options[:content_file] && content
      )
      puts JSON.pretty_generate(result)
      0
    end

    def continuation_parser
      record_parser.tap do |parser|
        parser.banner = 'Usage: shaka review continuation --ledger PATH --head SHA --reviewers N [--content-file PATH]'
        parser.on('--reviewers N', Integer) { |value| @options[:reviewers] = value }
      end
    end

    def continuation_arguments?
      @arguments.empty? && @options[:ledger] && @options[:head] && @options[:reviewers]&.positive?
    end
  end
end
