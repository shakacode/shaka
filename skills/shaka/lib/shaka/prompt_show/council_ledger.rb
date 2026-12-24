# frozen_string_literal: true

require 'optparse'
require_relative '../evidence/review'
require_relative '../repository_config/review_limit'

module Shaka
  module PromptShow
    # `prompt show review --filled --council`: whether the ledger could record this reviewer's report.
    module CouncilLedger
      FLAG = '--council'

      def self.validate!(options)
        raise OptionParser::InvalidArgument, "#{FLAG} requires --ledger and --repository" unless
          options[:ledger] && options[:repository]
      end

      private

      # Refuses now what `review check --ledger` would refuse after the delegates ran. Both read the settings
      # through one capture, so a change between them is seen by whichever runs next.
      def check_council!
        current = { root:, settings_ref: @options[:criteria_ref], repository: @options[:repository],
                    reviewer: @requested_reviewer.to_s }
        Evidence::Review.start(current, action: 'check')
        @ledger.settings = current.fetch(:ledger_settings)
        @ledger.check_host_start!(base: @options[:base], head:, reviewer: reviewer_identity.to_h,
                                  max_rounds: RepositoryConfig::ReviewLimit.from(current[:validated_config].review))
      end
    end
  end
end
