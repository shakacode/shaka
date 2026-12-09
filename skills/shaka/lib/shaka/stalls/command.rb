# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../defaults'
require_relative '../error'
require_relative '../github'
require_relative '../github/stall_alert'
require_relative '../public_comments/writers'
require_relative '../stalls'
require_relative 'reader'

module Shaka
  class Stalls
    # `shaka stalls OWNER/REPO`: prints the stalled open PRs as JSON, and with --post keeps one alert
    # comment on each. It runs on demand, so a scheduled workflow can call it later.
    module Command
      QUIET_HOURS = Defaults.fetch('runtime', 'stalls', 'quiet_hours')
      CHECK_WAIT_HOURS = Defaults.fetch('runtime', 'stalls', 'check_wait_hours')
      REPOSITORY = %r{\A[\w-]+/[\w.-]+\z}
      WRITE_PERMISSIONS = %w[write admin].freeze

      module_function

      # `writers` looks up which logins have write access; it defaults to GitHub's repository permissions.
      def run(arguments, runner: nil, now: Time.now, writers: nil)
        options = parse(arguments)
        return 0 if options[:help]
        raise Error, 'Expected OWNER/REPO.' unless arguments.length == 1 && arguments.first.match?(REPOSITORY)

        report(scan(arguments.first, options, now:, runner:, writers:))
      rescue OptionParser::ParseError, Error, SystemCallError, JSON::ParserError => e
        warn "shaka stalls: #{e.message.gsub(/[\r\n]+/, ' ')}"
        1
      end

      # A failed alert write fails the run after every PR has had its turn, so a scheduled job shows it.
      def report(result)
        puts JSON.generate(result)
        result.fetch('post_errors', []).empty? ? 0 : 1
      end

      def scan(repository, options, now:, runner:, writers:)
        pulls = Reader.new(repository, runner || default_runner).pulls
        activity = Activity.new(writers: (writers || method(:repository_writers)).call(repository, pulls))
        Stalls.new(now:, quiet_hours: options[:quiet_hours], check_wait_hours: options[:check_wait_hours],
                   activity:).call(pulls, poster: (poster(repository) if options[:post]))
      end

      def poster(repository)
        ->(number, stalled, cleared) { GitHub.new(repository, number).stall_alert(stalled:, cleared:) }
      end

      # Organization membership alone can mean read access, so each commenter's permission is looked up once.
      def repository_writers(repository, pulls)
        logins = Activity.commenters(pulls)
        return [] if logins.empty?

        PublicComments::Writers.new(GitHub.new(repository, pulls.first['number'])).permissions(logins)
                               .select { |_, permission| WRITE_PERMISSIONS.include?(permission) }.keys
      end

      def default_runner = ->(argv, input) { Open3.capture3(*argv, stdin_data: input) }

      def parse(arguments)
        options = { quiet_hours: QUIET_HOURS, check_wait_hours: CHECK_WAIT_HOURS }
        parser(options).parse!(arguments)
        options
      end

      def parser(options)
        OptionParser.new do |flags|
          flags.banner = 'Usage: shaka stalls OWNER/REPO [--quiet-hours N] [--check-wait-hours N] [--post]'
          flags.on('--quiet-hours N', Float) { options[:quiet_hours] = hours(it) }
          flags.on('--check-wait-hours N', Float) { options[:check_wait_hours] = hours(it) }
          flags.on('--post', 'Write or clear one alert comment on each PR') { options[:post] = true }
          flags.on('-h', '--help') do
            puts flags
            options[:help] = true
          end
        end
      end

      def hours(value)
        raise Error, 'Thresholds must be positive hours.' unless value.positive?

        (value % 1).zero? ? value.to_i : value
      end
    end
  end
end
