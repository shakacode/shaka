# frozen_string_literal: true

module Shaka
  module Install
    # Parses the selections specific to a take-over.
    module TakeOverFlags
      private

      def take_over_options(parser)
        parser.on('--take-over', 'Move every host link from the checkout that owns them to this one') do
          @options[:take_over] = true
        end
        parser.on('--approval-file PATH', 'Verify the approved take-over checkouts, commits, and links') do |path|
          @options[:approval_file] = path
        end
        parser.on('--recover-pending', 'Take over an interrupted Codex tower update at its approved pending SHA') do
          @options[:recover_pending] = true
        end
      end

      def validate_take_over
        validate_approval_file
        return if !@options[:take_over] ||
                  (@actions.empty? && @options[:agents].empty? && @options[:names] == ['shaka'])

        raise ArgumentError, 'Use --take-over alone or with an approval file and source or destination options'
      end

      def validate_approval_file
        approval_file = @options[:approval_file]
        raise ArgumentError, '--recover-pending needs --approval-file' if @options[:recover_pending] && !approval_file
        return unless approval_file
        return if @options[:take_over] && @options[:directory]

        raise ArgumentError, '--approval-file requires --take-over and --directory'
      end
    end
  end
end
