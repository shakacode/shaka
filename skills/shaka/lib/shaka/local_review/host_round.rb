# frozen_string_literal: true

require 'optparse'
require_relative '../error'
require_relative '../prompt_show/filled_review'
require_relative '../publication/text'

module Shaka
  # `review check --ledger`: records a checked report as the next round, with every field set by code.
  # The prompt fields come from the same settings and commits `prompt show --filled` reads.
  class LocalReviewHostRound < PromptShow::FilledReview
    REQUIRED = %i[root base settings_ref repository reviewer report].freeze
    ONLY = %i[base coverage].freeze
    CHECKED = %w[head reviewer report evidence review_policy].freeze
    TIMEOUT_SECONDS = 120

    def self.validate!(options)
      return refuse_without_ledger!(options) unless options[:ledger]

      missing = REQUIRED.find { |key| options[key].to_s.strip.empty? }
      raise OptionParser::MissingArgument, "#{flag(missing)} is required with --ledger" if missing

      PublicationText.single_line(options[:coverage], '--coverage') if options.key?(:coverage)
    end

    def self.refuse_without_ledger!(options)
      extra = ONLY.find { |key| options.key?(key) }
      raise OptionParser::InvalidArgument, "#{flag(extra)} works only with --ledger" if extra
    end

    def self.flag(key) = "--#{key.to_s.tr('_', '-')}"
    private_class_method :refuse_without_ledger!, :flag

    def initialize(options)
      super(options.merge(criteria_ref: options[:settings_ref], timeout_seconds: TIMEOUT_SECONDS))
    end

    # The check's result naming its round, or the reason nothing was recorded.
    def record(check)
      original_path = ENV.fetch('PATH', nil)
      return check unless check['status'] == 'reported'

      refuse_unbound!(check)
      check.merge(kept(append(host_round(check))))
    rescue Error, SystemCallError, JSON::ParserError => e
      check.merge('status' => 'not_completed', 'reason' => "Not recorded: #{e.message}")
    ensure
      ENV['PATH'] = original_path
    end

    private

    # `evidence verify` would reject this result, and a recorded round cannot be checked again.
    def refuse_unbound!(check)
      raise Error, "check it from a clean checkout of #{head}." if check['review_provisional']
      raise Error, 'the checkout or settings changed during the check; run it again.' if check['inputs_changed']
    end

    def host_round(check)
      check.slice(*CHECKED).merge(document.slice('prompt_source', 'criteria_ref'), 'coverage' => @options[:coverage])
           .compact
    end

    def append(round)
      ledger.settings = @options[:ledger_settings]
      ledger.host_round_number(round, base: @options[:base]) || append_new(round)
    end

    def append_new(round)
      ledger.append_host!(base: @options[:base], round:, max_rounds: review_round_limit) do
        check_history! if ledger.last_head
      end
      ledger.rounds.size
    end

    def kept(number)
      { 'report' => ledger.rounds[number - 1].fetch('report'), 'ledger' => ledger.path, 'round' => number,
        'ledger_warning' => LocalReviewBundle.warning(ledger.path) }.compact
    end

    # The report is already written, so its prompt's earlier findings are not read again.
    def read_ledger = nil
  end
end
