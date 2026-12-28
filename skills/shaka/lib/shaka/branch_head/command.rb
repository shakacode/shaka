# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative '../branch_head'
require_relative '../error'

module Shaka
  class BranchHead
    # Parses `shaka branch check|accept|push` and prints the result; a state that pauses work exits 2.
    module Command
      OPERATIONS = %w[check accept push].freeze
      PAUSE_EXIT = 2

      module_function

      def run(arguments)
        operation = arguments.shift
        options = parse(operation, arguments)
        return 0 unless options

        result = perform(operation, BranchHead.new(root: options[:root]), options)
        report(result, options[:expect])
      rescue OptionParser::ParseError, SystemCallError, Shaka::Error => e
        warn "shaka: #{BranchHead.redact(e.message)}"
        1
      end

      def report(result, expect)
        safe = BranchHead::SAFE.include?(result['state'])
        if safe && expect && !result['pushed']
          result['guidance'] = 'Nothing pushed. Pause and compare the local commit with --expect-head and the remote.'
          safe = false
        end
        puts JSON.pretty_generate(result)
        safe ? 0 : PAUSE_EXIT
      end

      def perform(operation, head, options)
        case operation
        when 'check' then head.check
        when 'accept' then head.accept(options[:head], absent: options[:absent])
        else head.push(rewrite: options[:rewrite], expect: options.fetch(:expect, {}))
        end
      end

      def parse(operation, arguments)
        unless OPERATIONS.include?(operation)
          raise OptionParser::InvalidArgument, "Usage: shaka branch #{OPERATIONS.join('|')}"
        end

        options = { root: Dir.pwd }
        parser = option_parser(operation, options)
        parser.parse!(arguments)
        return puts(parser) if options[:help]
        raise OptionParser::InvalidArgument, parser.to_s unless arguments.empty?

        options.merge(root: File.realpath(options[:root]))
      end

      def option_parser(operation, options)
        OptionParser.new do |flags|
          flags.banner = "Usage: shaka branch #{operation} [--root DIR]"
          flags.on('--root DIR', 'Checkout with the task branch checked out') { |value| options[:root] = value }
          operation_flags(operation, flags, options)
          flags.on('-h', '--help', 'Show usage') { options[:help] = true }
        end
      end

      def operation_flags(operation, flags, options)
        accept_flags(flags, options) if operation == 'accept'
        return unless operation == 'push'

        flags.banner += ' [--rewrite] [--expect-head SHA]'
        flags.on('--expect-head SHA', 'Push only this local commit') { |sha| options[:expect] = { 'local' => sha } }
        flags.on('--rewrite', 'Allow replacing the accepted head, as an intended rebase does') do
          options[:rewrite] = true
        end
      end

      def accept_flags(flags, options)
        flags.banner += ' (--head SHA | --absent)'
        flags.on('--head SHA', 'Live remote head to accept') { |value| options[:head] = value }
        flags.on('--absent', 'Accept that the branch is not on the remote') { options[:absent] = true }
      end

      private_class_method :report, :perform, :parse, :option_parser,
                           :operation_flags,
                           :accept_flags
    end
  end
end
