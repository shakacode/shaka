# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'private_setup'
require_relative 'check_report'
require_relative 'policy_options'

module Shaka
  class Seam
    # Parses local-only setup and recovery commands independently of trusted policy.
    class PrivateCommand
      include PolicyOptions

      OPERATIONS = %w[setup check inspect list restore].freeze

      def self.run(arguments)
        new(arguments).run
      end

      def initialize(arguments)
        @arguments = arguments.dup
        @options = {}
      end

      def run
        operation = @arguments.shift
        return 0.tap { puts option_parser(nil) } if %w[-h --help].include?(operation)

        output = execute(operation, parse(operation))
        puts JSON.pretty_generate(output)
        0
      end

      private

      # Returns the repository root the operation acts on.
      def parse(operation)
        raise OptionParser::InvalidArgument, operation unless OPERATIONS.include?(operation)

        option_parser(operation).parse!(@arguments)
        raise OptionParser::InvalidArgument, @arguments.join(' ') unless @arguments.empty?

        File.realpath(@options.fetch(:root, Dir.pwd))
      end

      def execute(operation, root)
        return setup(root) if operation == 'setup'
        return CheckReport.private_settings(root:, ref: @options[:ref]).to_h if operation == 'check'

        recovery = recovery_for(operation, root)
        return recovery.inspect_checkout(ref: @options[:ref]) if operation == 'inspect'
        return recovery.list if operation == 'list'

        recovery.restore(to: @options[:to], id: @options[:id], previous: @options.fetch(:previous, false))
      end

      def recovery_for(operation, root)
        raise Error, '--to is required for private restore' if operation == 'restore' && !@options[:to]

        needs_identity = operation == 'inspect'
        PrivateRecovery.new(root:, assign_identity: needs_identity)
      end

      def setup(root)
        raise Error, '--ref is required for private setup' unless @options[:ref]

        setup = PrivateSetup.new(root:, ref: @options[:ref], options: @options.except(:plan))
        @options[:plan] ? setup.plan : setup.setup
      end

      def option_parser(operation)
        OptionParser.new do |flags|
          flags.banner = 'Usage: shaka seam private setup|check|inspect|list|restore --root DIR [options]'
          flags.on('--root DIR') { |value| @options[:root] = value }
          add_setup_options(flags) if operation == 'setup'
          flags.on('--ref SHA') { |value| @options[:ref] = value } if %w[check inspect].include?(operation)
          add_restore_options(flags) if operation == 'restore'
        end
      end

      def add_restore_options(flags)
        flags.on('--id ID') { |value| @options[:id] = value }
        flags.on('--to PATH') { |value| @options[:to] = value }
        flags.on('--previous') { @options[:previous] = true }
      end

      def add_setup_options(flags)
        flags.on('--ref SHA') { |value| @options[:ref] = value }
        flags.on('--from ID') { |value| @options[:from] = value }
        flags.on('--plan', 'Print the configuration setup would write; write nothing') { @options[:plan] = true }
        flags.on('--no-personal-file', 'Skip the personal settings file for this run') do
          @options[:no_personal_file] = true
        end
        add_command_options(flags)
        add_review_options(flags)
        flags.on('--base-branch BRANCH') { |value| @options[:base_branch] = value }
      end

      def add_command_options(flags)
        %w[setup validate test validate-local trigger-hosted-ci].each do |name|
          flags.on("--#{name}-command COMMAND") { |value| @options[:"#{name.tr('-', '_')}_command"] = value }
        end
      end

      def add_review_options(flags)
        flags.on('--review-policy MODE', %w[always meaningful_changes none]) do |value|
          @options[:review_policy] = value
        end
        flags.on('--ci-review-job NAME') { |value| (@options[:ci_review_jobs] ||= []) << value }
        add_local_review_agent_flag(flags)
      end
    end
  end
end
