# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../branch_head/destination'
require_relative '../error'
require_relative '../finish'
require_relative '../github'
require_relative '../opening_publication'

module Shaka
  class Finish
    # Reads the live PR named on the command line, with its head's hosted checks, and prints its finish plan.
    module Command
      PULL = %r{\Ahttps://github\.com/([^/]+/[^/]+)/pull/(\d+)/?\z}

      # `runner` takes (argv, stdin_data:) like GitHub's; without one, gh comes from outside the checkout.
      def self.run(arguments, runner: nil)
        options = parse(arguments)
        return 0 unless options

        plan = runner ? plan_with(options, runner) : guarded(options) { |trusted| plan_with(options, trusted) }
        puts JSON.pretty_generate(plan)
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
          flags.on('--root DIR', 'Checkout kept off PATH; its origin is compared') { |value| options[:root] = value }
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

      def self.plan_with(options, runner)
        repository = options.fetch(:repository)
        pull = read(repository, options.fetch(:number), runner)
        open = pull['state'] == 'OPEN'
        checks = open ? GitHub.new(repository, pull['number'], runner:).rest_checks(pull['headRefOid']) : []
        plan = Finish.new(pull, checks:, review: options[:review], screenshots: options[:screenshots]).plan
        with_origin(plan, options[:root])
      end

      def self.read(repository, number, runner)
        output, error, status = runner.call(['gh', 'pr', 'view', number.to_s, '--repo', repository,
                                             '--json', FIELDS.join(',')], stdin_data: '')
        raise Error, "Cannot read #{repository}##{number}: #{error.strip}" unless status.success?

        JSON.parse(output)
      end

      # A fork's author controls the checkout, so gh comes from outside it and runs in a neutral directory.
      def self.guarded(options)
        OpeningPublication.with_safe_path(root: options.fetch(:root, Dir.pwd)) do |_root, gh, neutral|
          raise Error, 'GitHub CLI is unavailable; install gh and authenticate.' unless gh

          yield(->(argv, stdin_data:) { Open3.capture3(gh, *argv.drop(1), stdin_data:, chdir: neutral) })
        end
      end

      # `branch push` sends to origin's push URL, so fixes go only where that URL names the PR's head repository.
      def self.with_origin(plan, root)
        fixes = plan['fixes']
        return plan unless root && fixes['push']

        env, git = BranchHead::Destination.runtime(root)
        url, _error, status = Open3.capture3(env, git, '-C', root, 'remote', 'get-url', '--push', 'origin')
        matches = status.success? && Finish.same_repository?(url, fixes['repository'])
        plan.merge('fixes' => fixes.merge('origin_matches' => matches))
      end

      private_class_method :parse, :option_parser, :target, :plan_with, :read, :guarded, :with_origin
    end
  end
end
