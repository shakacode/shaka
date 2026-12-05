# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../error'
require_relative '../finish'
require_relative '../opening_publication'
require_relative 'push'
require_relative 'reads'
require_relative 'reread'

module Shaka
  class Finish
    # Reads the live PR named on the command line, with its head's hosted checks, and prints its finish plan,
    # a reread's comparison with an earlier plan, or the result of pushing fix commits.
    module Command
      PULL = %r{\Ahttps://github\.com/([^/]+/[^/]+)/pull/(\d+)/?\z}
      SWITCHES = { 'review' => 'The prompt asked for review, such as "with review"',
                   'screenshots' => 'The prompt asked for UI evidence, such as "with screenshots"',
                   'reread' => 'A reread during publication; accepts a draft' }.freeze

      PAUSE_EXIT = 2

      # `runner` takes (argv, stdin_data:) like GitHub's; without one, gh comes from outside the checkout.
      # `names` checks a push URL against the head repository; tests replace it to push to a local origin.
      def self.run(arguments, runner: nil, names: Finish.method(:names_repository?))
        options = parse(arguments)
        return 0 unless options

        result = if runner then perform(options, runner, names)
                 else guarded(options) { |trusted| perform(options, trusted, names) }
                 end
        puts JSON.pretty_generate(result)
        options[:push] && !(result['pushed'] == true && BranchHead::SAFE.include?(result['state'])) ? PAUSE_EXIT : 0
      rescue OptionParser::ParseError, JSON::ParserError, SystemCallError, Shaka::Error => e
        warn "shaka: #{BranchHead.redact(e.message)}"
        1
      end

      def self.parse(arguments)
        options = {}
        parser = option_parser(options)
        parser.parse!(arguments)
        return puts(parser) if options[:help]

        if options[:since] ? !options[:reread] : (options[:pushed] || options[:drafted])
          raise OptionParser::InvalidArgument, '--since needs --reread; --pushed and --drafted need --since'
        end
        raise OptionParser::InvalidArgument, '--push takes no --reread' if options[:push] && options[:reread]

        options.merge(target(arguments, parser))
      end

      def self.option_parser(options)
        OptionParser.new do |flags|
          flags.banner = 'Usage: shaka finish OWNER/REPO NUMBER|PR_URL [--review] [--screenshots] [--root DIR] ' \
                         '[--reread [--since PLAN [--pushed SHA] [--drafted]] | --push HEAD]'
          flags.on('--root DIR', 'Checkout kept off PATH (default: .)') { |value| options[:root] = value }
          SWITCHES.each { |name, text| flags.on("--#{name}", text) { options[name.to_sym] = true } }
          reread_flags(flags, options)
          flags.on('-h', '--help', 'Show usage') { options[:help] = true }
        end
      end

      def self.reread_flags(flags, options)
        flags.on('--since PLAN', 'With --reread: compare with this earlier plan') { |value| options[:since] = value }
        flags.on('--pushed SHA', 'With --since: the head finish --push reported') { |value| options[:pushed] = value }
        flags.on('--drafted', 'With --since: this finish published a blocked checkpoint since that plan') do
          options[:drafted] = true
        end
        flags.on('--push HEAD', "Push fix commits built on HEAD, the plan's head, to the PR's own branch") do |value|
          options[:push] = value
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

      def self.perform(options, runner, names)
        plan = plan_with(options, runner) # without --reread, refuses a draft, which may be the author's
        return Push.new(plan, head: options[:push], root: root(options), names:).run if options[:push]
        return plan unless options[:since]

        before = saved_plan(options[:since], plan)
        plan.merge('reread' => Reread.decide(before, plan, **options.slice(:pushed, :drafted)))
      end

      def self.saved_plan(path, plan)
        before = JSON.parse(File.read(path, encoding: 'UTF-8'))
        return before if before.is_a?(Hash) && before['url'] == plan['url']

        raise Error, "#{path} is not a finish plan of #{plan['url']}."
      end

      def self.plan_with(options, runner)
        reads = Reads.new(options.fetch(:repository), runner)
        pull = reads.pull(options.fetch(:number))
        checks, settings = pull['state'] == 'OPEN' ? reads.head_facts(pull) : []
        Finish.new(pull, checks:, settings_change: settings, default_branch: reads.default_branch,
                         **options.slice(:review, :screenshots, :reread))
              .plan.merge('merge_base' => Reads.merge_base(root(options), pull))
      end

      def self.root(options) = File.realpath(options.fetch(:root, Dir.pwd))

      # A fork's author controls the checkout, so gh comes from outside it and runs in a neutral directory.
      def self.guarded(options)
        OpeningPublication.with_safe_path(root: options.fetch(:root, Dir.pwd)) do |_root, gh, neutral|
          raise Error, 'GitHub CLI is unavailable; install gh and authenticate.' unless gh

          yield(->(argv, stdin_data:) { Open3.capture3(gh, *argv.drop(1), stdin_data:, chdir: neutral) })
        end
      end

      private_class_method :parse, :option_parser, :reread_flags, :target, :perform, :saved_plan, :plan_with, :root,
                           :guarded
    end
  end
end
