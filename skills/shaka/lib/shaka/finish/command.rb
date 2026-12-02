# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../branch_head/destination'
require_relative '../error'
require_relative '../finish'
require_relative '../github'
require_relative '../opening_publication'
require_relative '../publication/feature_guard'

module Shaka
  class Finish
    # Reads the live PR named on the command line, with its head's hosted checks, and prints its finish plan.
    module Command
      PULL = %r{\Ahttps://github\.com/([^/]+/[^/]+)/pull/(\d+)/?\z}
      SWITCHES = { 'review' => 'The prompt asked for review, such as "with review"',
                   'screenshots' => 'The prompt asked for UI evidence, such as "with screenshots"',
                   'reread' => 'A reread during publication; accepts a draft' }.freeze
      # A remote URL, HTTPS or SSH, naming a GitHub repository.
      REMOTE = %r{\A(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+?)(?:\.git)?/?\z}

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
          flags.banner = 'Usage: shaka finish OWNER/REPO NUMBER|PR_URL [--review] [--screenshots] [--reread] ' \
                         '[--root DIR]'
          flags.on('--root DIR', 'Checkout kept off PATH; its origin is compared') { |value| options[:root] = value }
          SWITCHES.each { |name, text| flags.on("--#{name}", text) { options[name.to_sym] = true } }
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
        github = GitHub.new(repository, pull['number'], runner:)
        checks, settings = pull['state'] == 'OPEN' ? head_facts(github, pull) : []
        plan = Finish.new(pull, checks:, settings_change: settings,
                                **options.slice(:review, :screenshots, :reread)).plan
        with_origin(plan, options[:root])
      end

      # The head's hosted checks, and whether the PR changes Shaka's settings, which only a setup or migration
      # publication may carry: a finish must know before it pushes a fix it could not then describe.
      def self.head_facts(github, pull)
        paths = FeaturePublication.paths(github, { 'changed_files' => pull['changedFiles'] })
        [github.rest_checks(pull['headRefOid']), paths.any? { |path| Configuration::FeatureGuard.configuration?(path) }]
      end

      def self.read(repository, number, runner)
        output, error, status = runner.call(['gh', 'pr', 'view', number.to_s, '--repo', repository,
                                             '--json', FIELDS.join(',')], stdin_data: '')
        raise Error, "Cannot read #{repository}##{number}: #{error.strip}" unless status.success?

        pull = JSON.parse(output)
        # Later publication commands use the same gh host, so a PR from any other host stops the finish here.
        expected = "https://github.com/#{repository}/pull/#{number}"
        raise Error, "GitHub returned #{pull['url']}, not #{expected}." unless pull['url'].to_s.casecmp?(expected)

        pull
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
        matches = status.success? && same_repository?(url, fixes['repository'])
        plan.merge('fixes' => fixes.merge('origin_matches' => matches))
      end

      # GitHub compares owner and name without case.
      def self.same_repository?(url, repository)
        named = url.to_s.strip[REMOTE, 1]
        !named.nil? && named.casecmp?(repository)
      end

      private_class_method :same_repository?, :head_facts, :parse, :option_parser, :target, :plan_with, :read,
                           :guarded, :with_origin
    end
  end
end
