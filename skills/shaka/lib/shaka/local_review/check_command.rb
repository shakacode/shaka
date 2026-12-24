# frozen_string_literal: true

require 'optparse'
require_relative '../call_log'
require_relative 'host_round'

module Shaka
  # `shaka review check`: checks a report Shaka did not launch and, with `--ledger`, records it as a round.
  module LocalReviewCheckCommand
    FLAGS = %w[head reviewer report not-run-reason root settings-ref repository base ledger].freeze

    private

    def check(parser)
      raise OptionParser::InvalidArgument, parser.to_s unless @arguments.empty?

      LocalReviewHostRound.validate!(@options)
      result = dispatch('check')
      present(@options[:ledger] ? LocalReviewHostRound.new(@options).record(result) : result)
    end

    def check_parser
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka review check --head SHA (--reviewer ID --report PATH | --not-run-reason TEXT)'
        flags.separator '  --settings-ref requires --repository and --root.'
        flags.separator '  --ledger records the report as a round; it requires --settings-ref and --base.'
        FLAGS.each do |key|
          flags.on("--#{key} VALUE") { |value| CallLog.tag(key => @options[key.tr('-', '_').to_sym] = value) }
        end
        flags.on('--coverage TEXT', 'With --ledger: who reviewed and how') { |value| @options[:coverage] = value }
        flags.on('-h', '--help') { @options[:help] = true }
      end
    end
  end
end
