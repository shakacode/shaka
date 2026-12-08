# frozen_string_literal: true

module Shaka
  module Install
    # Parses the selections specific to a take-over.
    module TakeOverFlags
      COMMIT_ID = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

      private

      def take_over_options(parser)
        parser.on('--take-over', 'Move every host link from the checkout that owns them to this one') do
          @options[:take_over] = true
        end
        parser.on('--expect-revision SHA', 'Require the approved commit in the prepared take-over checkout') do |sha|
          @options[:expected_revision] = sha
        end
        parser.on('--recover-pending', 'Take over an interrupted Codex tower update at its approved pending SHA') do
          @options[:recover_pending] = true
        end
      end

      def validate_take_over
        validate_expected_revision
        return if !@options[:take_over] ||
                  (@actions.empty? && @options[:agents].empty? && @options[:names] == ['shaka'])

        raise ArgumentError, 'Use --take-over alone or with --directory, --repository, --branch, or --skills-dir'
      end

      def validate_expected_revision
        expected = @options[:expected_revision]
        raise ArgumentError, '--recover-pending requires --expect-revision' if @options[:recover_pending] && !expected
        return unless expected
        return if @options[:take_over] && @options[:directory] && COMMIT_ID.match?(expected)

        raise ArgumentError, '--expect-revision requires --take-over, --directory, and a full commit SHA'
      end
    end
  end
end
