# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative 'error'
require_relative 'graphql_refusal'

module Shaka
  # Opens a task's pull request with an empty body, which `description` then fills. It runs `gh pr create`, and
  # only when GitHub refuses GraphQL, as Claude Code cloud sessions do, opens the same pull request over REST.
  # Both calls name github.com, so a GH_HOST set for another server cannot receive the write.
  module PullOpen
    USAGE = 'Usage: shaka pr open OWNER/REPO --head BRANCH --base BRANCH --title TITLE [--draft]'
    REPOSITORY = %r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z}
    URL = %r{\Ahttps://github\.com/([\w.-]+/[\w.-]+)/pull/([1-9]\d*)\z}

    module_function

    def run(arguments, runner: ->(argv, stdin_data:) { Open3.capture3(*argv, stdin_data:) })
      options = parse(arguments)
      return 0 if options[:help]

      puts JSON.generate(create(repository(arguments), options, runner))
      0
    rescue OptionParser::ParseError, Error => e
      warn "shaka pr open: #{e.message.gsub(/[\r\n]+/, ' ')}"
      1
    end

    def create(repository, options, runner)
      github_host!
      argv = ['gh', 'pr', 'create', '--repo', "github.com/#{repository}", '--head', options[:head],
              '--base', options[:base], '--title', options[:title], '--body', '']
      argv << '--draft' if options[:draft]
      stdout, stderr, status = runner.call(argv, stdin_data: '')
      return opened(stdout.strip, repository, 'graphql') if status.success?
      raise Error.from_gh("gh pr create failed (exit #{status.exitstatus}): #{reason(stderr)}", stderr) unless
        GraphqlRefused.refusal?(stderr)

      over_rest(repository, options, runner)
    end

    # A failed or lost answer may still have opened the pull request, so the error says to look before retrying.
    def over_rest(repository, options, runner)
      fields = { title: options[:title], head: options[:head], base: options[:base], body: '',
                 draft: options[:draft] == true }
      argv = ['gh', 'api', '--hostname', 'github.com', "repos/#{repository}/pulls", '--method', 'POST', '--input', '-']
      stdout, stderr, status = runner.call(argv, stdin_data: JSON.generate(fields))
      unless status.success?
        raise Error.from_gh('GitHub refused GraphQL, and opening the pull request over REST failed (exit ' \
                            "#{status.exitstatus}): #{reason(stderr)} Check whether it exists before retrying.", stderr)
      end

      opened(parsed_url(stdout), repository, 'rest')
    end

    # Intake verified the destination through gh, which follows GH_HOST; a write to github.com must not follow
    # a check made on another server.
    def github_host!
      host = ENV.fetch('GH_HOST', 'github.com')
      return if host.casecmp?('github.com')

      raise Error, "pr open writes to github.com, but GH_HOST names #{host}; unset it or open the PR there."
    end

    # GitHub's own reason, such as an existing pull request or a missing branch, on one bounded line.
    def reason(stderr) = stderr.to_s.split.join(' ')[0, 500]

    def parsed_url(stdout)
      pull = JSON.parse(stdout)
      pull['html_url'] if pull.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    def opened(url, repository, route)
      match = URL.match(url.to_s)
      unless match && match[1].casecmp?(repository)
        raise Error, "GitHub did not report the new pull request's URL; check #{repository} before retrying."
      end

      { 'repository' => repository, 'number' => Integer(match[2], 10), 'url' => url, 'openedOver' => route }
    end

    def repository(arguments)
      name = arguments.first
      return name if arguments.length == 1 && name.ascii_only? && name.match?(REPOSITORY)

      raise Error, 'Expected one OWNER/REPO argument.'
    end

    def parse(arguments)
      options = {}
      flags(options).parse!(arguments)
      return options if options[:help] || %i[head base title].all? { |name| text?(options[name]) }

      raise Error, 'Expected --head, --base, and --title.'
    end

    def flags(options)
      OptionParser.new do |flags|
        flags.banner = USAGE
        %w[head base title].each { |name| flags.on("--#{name} VALUE") { |value| options[name.to_sym] = value } }
        flags.on('--draft') { options[:draft] = true }
        flags.on('-h', '--help') do
          puts flags
          options[:help] = true
        end
      end
    end

    def text?(value) = value.is_a?(String) && !value.strip.empty?
  end
end
