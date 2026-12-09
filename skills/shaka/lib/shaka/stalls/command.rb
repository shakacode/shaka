# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../defaults'
require_relative '../error'
require_relative '../github'
require_relative '../github/stall_alert'
require_relative '../stalls'

module Shaka
  class Stalls
    # `shaka stalls OWNER/REPO`: prints the stalled open PRs as JSON, and with --post keeps one alert
    # comment on each. It runs on demand, so a scheduled workflow can call it later.
    module Command
      QUIET_HOURS = Defaults.fetch('runtime', 'stalls', 'quiet_hours')
      CHECK_WAIT_HOURS = Defaults.fetch('runtime', 'stalls', 'check_wait_hours')
      PAGE = 25
      REPOSITORY = %r{\A[\w-]+/[\w.-]+\z}
      QUERY = <<~GRAPHQL.freeze
        query($owner: String!, $name: String!, $after: String) {
          repository(owner: $owner, name: $name) {
            pullRequests(states: OPEN, first: #{PAGE}, after: $after) {
              pageInfo { hasNextPage endCursor }
              nodes {
                number url isCrossRepository body createdAt lastEditedAt editor { __typename }
                commits(last: 1) { nodes { commit { committedDate statusCheckRollup { state } } } }
                comments(last: 100) {
                  totalCount
                  nodes { body createdAt lastEditedAt authorAssociation author { __typename login } }
                }
              }
            }
          }
        }
      GRAPHQL

      module_function

      def run(arguments, runner: nil, now: Time.now)
        options = parse(arguments)
        return 0 if options[:help]
        raise Error, 'Expected OWNER/REPO.' unless arguments.length == 1 && arguments.first.match?(REPOSITORY)

        report(scan(arguments.first, options, runner || default_runner, now))
      rescue OptionParser::ParseError, Error, SystemCallError, JSON::ParserError => e
        warn "shaka stalls: #{e.message.gsub(/[\r\n]+/, ' ')}"
        1
      end

      # A failed alert write fails the run after every PR has had its turn, so a scheduled job shows it.
      def report(result)
        puts JSON.generate(result)
        result.fetch('post_errors', []).empty? ? 0 : 1
      end

      def scan(repository, options, runner, now)
        poster = (if options[:post]
                    lambda do |number, stalled, cleared|
                      GitHub.new(repository, number).stall_alert(stalled:, cleared:)
                    end
                  end)
        Stalls.new(now:, quiet_hours: options[:quiet_hours], check_wait_hours: options[:check_wait_hours])
              .call(open_pulls(repository, runner), poster:)
      end

      def open_pulls(repository, runner)
        owner, name = repository.split('/')
        pulls = []
        after = nil
        loop do
          page = graphql(runner, owner:, name:, after:).dig('repository', 'pullRequests')
          raise Error, 'GitHub returned no pull request list.' unless page

          pulls.concat(page.fetch('nodes'))
          return pulls unless page.dig('pageInfo', 'hasNextPage')

          after = page.dig('pageInfo', 'endCursor')
        end
      end

      def graphql(runner, **variables)
        out, err, status = runner.call(['gh', 'api', 'graphql', '--input', '-'],
                                       JSON.generate(query: QUERY, variables:))
        raise Error, "GitHub GraphQL failed: #{err.strip}" unless status.success?

        response = JSON.parse(out)
        raise Error, 'GitHub GraphQL returned errors.' if response['errors'] || !response['data'].is_a?(Hash)

        response['data']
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
