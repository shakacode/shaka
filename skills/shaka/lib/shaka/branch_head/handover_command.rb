# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative '../branch_head'
require_relative '../doctor/bounded_command'
require_relative '../error'
require_relative '../local_review/path_guard'
require_relative 'destination'
require_relative 'handover'
require_relative 'ownership'

module Shaka
  class BranchHead
    # Parses `shaka handover release|pickup|status --pr OWNER/REPO#NUMBER` and prints the result. Ownership lives on
    # the PR, so these commands name it; `shaka branch` stays about origin's same-named branch. The caller's owner tag
    # names its chat, so no checkout state decides ownership. A state in which this chat must not work on the PR
    # exits 2.
    module HandoverCommand
      OPERATIONS = %w[release pickup status].freeze
      CONTINUE = %w[holds picked_up].freeze
      PR = %r{\A(?<repository>[\w.-]+/[\w.-]+)#(?<number>\d+)\z}
      # Check runs and commit statuses, each as conclusion and state, for the release report.
      CHECKS = { 'check-runs' => '.check_runs[] | {conclusion, state: .status}',
                 'status' => '.statuses[] | {state}' }.freeze
      FLAGS = { 'release' => ['--maintainer', 'Release for an owner who cannot (maintain or admin role)'],
                'pickup' => ['--override', 'Take over an unreleased PR a maintainer confirmed abandoned'] }.freeze

      module_function

      def run(arguments)
        operation = arguments.shift
        options = parse(operation, arguments)
        return 0 unless options

        result = outcome(operation, options)
        puts JSON.pretty_generate(result)
        CONTINUE.include?(result['state']) ? 0 : 2
      rescue OptionParser::ParseError, SystemCallError, JSON::ParserError, Shaka::Error => e
        warn "shaka: #{BranchHead.redact(e.message)}"
        1
      end

      # Reads go over REST, so a session where GraphQL is refused can still check and hand over ownership.
      def outcome(operation, options)
        ownership = Ownership.new(options[:pr], *gh_runtime)
        return status(ownership, options[:owner_tag]) if operation == 'status'

        pull = JSON.parse(ownership.api("pulls/#{options[:pr][:number]}", '{state, head: .head.sha}'))
        raise Error, "The PR is #{pull['state']}; nothing to hand over." unless pull['state'] == 'open'

        hand_over(operation, ownership, pull, options)
      end

      def hand_over(operation, ownership, pull, options)
        handover = Handover.new(ownership, content(options))
        return handover.pickup(override: options[:override]) if operation == 'pickup'

        checks = CHECKS.flat_map { |path, filter| ownership.api("commits/#{pull['head']}/#{path}", filter).lines }
        handover.release(pull.merge('checks' => checks.map { JSON.parse(it) }), maintainer: options[:maintainer])
      end

      # Whether the chat with this owner tag still holds the PR, as every turn's check asks once the task has one.
      def status(ownership, tag)
        raise Error, "Pass --owner-tag TAG, the owner tag in this chat's WIP Details." unless tag

        state = ownership.state
        current = Ownership.pause(state, tag) || 'holds'
        { 'state' => current, 'owner' => state['owner'], 'decided_by' => state['url'],
          'guidance' => Ownership::GUIDANCE.fetch(current) }.compact
      end

      def content(options)
        path = options.fetch(:content_file) { raise Error, 'Pass --content-file PATH.' }
        content = JSON.parse(File.read(path, encoding: 'UTF-8'))
        raise Error, 'The content file must hold a JSON object.' unless content.is_a?(Hash)

        content
      rescue JSON::ParserError => e
        raise Error, "Cannot parse the content file: #{e.message}"
      end

      # A PATH without the invoking checkout's directories, a gh from it, and the filesystem root to run it from, so a
      # gh or configuration committed in the checkout never runs.
      def gh_runtime
        directory = File.realpath(Dir.pwd)
        checkout = begin
          Destination.worktree_root(directory)
        rescue Error
          directory
        end
        path = LocalReviewPathGuard.safe_path(ENV.fetch('PATH', ''), candidate_root: checkout, drop_candidate: true)
        gh = LocalReviewPathGuard.safe_executable(path, 'gh', checkout)
        raise Error, 'gh is not on PATH outside the checkout' unless gh

        [[{ 'PATH' => path }, gh], File.expand_path('/')]
      end

      def parse(operation, arguments)
        unless OPERATIONS.include?(operation)
          raise OptionParser::InvalidArgument, "Usage: shaka handover #{OPERATIONS.join('|')}"
        end

        options = {}
        parser = option_parser(operation, options)
        parser.parse!(arguments)
        return puts(parser) if options[:help]
        raise OptionParser::InvalidArgument, parser.to_s unless arguments.empty? && options[:pr]

        options
      end

      def option_parser(operation, options)
        OptionParser.new do |flags|
          flags.banner = "Usage: shaka handover #{operation} --pr OWNER/REPO#NUMBER"
          flags.on('--pr OWNER/REPO#NUMBER', 'The unfinished PR') do |value|
            options[:pr] = PR.match(value) || raise(OptionParser::InvalidArgument, '--pr needs OWNER/REPO#NUMBER')
          end
          operation_flags(operation, flags, options)
          flags.on('-h', '--help', 'Show usage') { options[:help] = true }
        end
      end

      def operation_flags(operation, flags, options)
        if operation == 'status'
          return flags.on('--owner-tag TAG', "This chat's WIP Details owner tag") do |value|
            options[:owner_tag] = value
          end
        end

        flags.on('--content-file PATH', 'JSON with identity, owner_tag, remaining, and unpushed') do |value|
          options[:content_file] = value
        end
        flag, text = FLAGS.fetch(operation)
        flags.on(flag, text) { options[flag.delete_prefix('--').to_sym] = true }
      end

      private_class_method :outcome, :hand_over, :content, :gh_runtime, :parse, :option_parser,
                           :operation_flags
    end
  end
end
