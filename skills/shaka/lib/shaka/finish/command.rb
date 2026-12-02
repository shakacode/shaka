# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../error'
require_relative '../finish'
require_relative '../opening_publication'

module Shaka
  class Finish
    # Reads the live PR named on the command line and prints its finish plan.
    module Command
      PULL = %r{\Ahttps://github\.com/([^/]+/[^/]+)/pull/(\d+)/?\z}

      def self.run(arguments, runner: nil)
        options = parse(arguments)
        return 0 unless options

        pull = runner ? read(options.fetch(:repository), options.fetch(:number), runner) : guarded_read(options)
        puts JSON.pretty_generate(Finish.new(pull, review: options[:review], screenshots: options[:screenshots]).plan)
        0
      rescue OptionParser::ParseError, JSON::ParserError, SystemCallError, Shaka::Error => e
        warn "shaka: #{e.message}"
        1
      end

      def self.parse(arguments)
        options = {}
        parser = option_parser(options)
        parser.parse!(arguments)
        return puts(parser) if options[:help]

        options.merge(target(arguments, parser))
      end

      def self.option_parser(options)
        OptionParser.new do |flags|
          flags.banner = 'Usage: shaka finish OWNER/REPO NUMBER|PR_URL [--review] [--screenshots] [--root DIR]'
          flags.on('--root DIR', 'Checkout kept off PATH (default: .)') { |value| options[:root] = value }
          flags.on('--review', 'The prompt asked for review, such as "with review"') { options[:review] = true }
          flags.on('--screenshots', 'The prompt asked for UI evidence, such as "with screenshots"') do
            options[:screenshots] = true
          end
          flags.on('-h', '--help', 'Show usage') { options[:help] = true }
        end
      end

      def self.target(arguments, parser)
        if arguments.one? && (match = arguments.first.match(PULL))
          return { repository: match[1], number: match[2] }
        end
        return { repository: arguments[0], number: arguments[1] } if arguments.length == 2 &&
                                                                     arguments[0].match?(%r{\A[^/\s]+/[^/\s]+\z}) &&
                                                                     arguments[1].match?(/\A\d+\z/)

        raise OptionParser::InvalidArgument, parser.banner
      end

      def self.read(repository, number, runner)
        output, error, status = runner.call('gh', 'pr', 'view', number.to_s, '--repo', repository,
                                            '--json', FIELDS.join(','))
        raise Error, "Cannot read #{repository}##{number}: #{error.strip}" unless status.success?

        JSON.parse(output)
      end

      # A fork's author controls the checkout, so gh comes from outside it and runs in a neutral directory.
      def self.guarded_read(options)
        OpeningPublication.with_safe_path(root: options.fetch(:root, Dir.pwd)) do |_root, gh, neutral|
          raise Error, 'GitHub CLI is unavailable; install gh and authenticate.' unless gh

          read(options.fetch(:repository), options.fetch(:number),
               ->(*argv) { Open3.capture3(gh, *argv.drop(1), chdir: neutral) })
        end
      end

      private_class_method :parse, :option_parser, :target, :read, :guarded_read
    end
  end
end
