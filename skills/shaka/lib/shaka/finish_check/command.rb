# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative '../finish_check'

module Shaka
  class FinishCheck
    # Parses `shaka finish-check` and prints its decision, writing the status with --publish.
    module Command
      BANNER = 'Usage: shaka finish-check OWNER/REPO NUMBER [--publish] [--target-url URL] [--exempt LOGIN]'

      def self.run(arguments)
        options = parse(arguments)
        return 0 unless options

        check = FinishCheck.new(GitHub.new(options[:repository], options[:number]), **options.slice(:exempt))
        puts JSON.pretty_generate(check.call(publish: options[:publish], target_url: options[:target_url]))
        0
      rescue OptionParser::ParseError, Shaka::Error => e
        warn "shaka: #{e.message}"
        1
      end

      def self.parse(arguments)
        options = {}
        parser = option_parser(options)
        parser.parse!(arguments)
        return puts(parser) if options[:help]
        raise OptionParser::InvalidArgument, parser.to_s unless arguments.length == 2

        options.merge(repository: arguments[0], number: arguments[1])
      end

      def self.option_parser(options)
        OptionParser.new do |flags|
          flags.banner = BANNER
          flags.on('--publish', "Write the #{CONTEXT} status on the PR head") { options[:publish] = true }
          flags.on('--target-url URL', 'Link the status to this page') { |url| options[:target_url] = url }
          flags.on('--exempt LOGIN', 'PR author that passes without a finish; repeat for each, replacing ' \
                                     "the default #{DEFAULT_EXEMPT.join(', ')}") do |login|
            (options[:exempt] ||= []) << login
          end
          flags.on('-h', '--help', 'Show usage') { options[:help] = true }
        end
      end

      private_class_method :parse, :option_parser
    end
  end
end
