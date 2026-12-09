# frozen_string_literal: true

require_relative 'bundle'
require_relative 'evidence'

module Shaka
  # Matches completed ledger entries using the identity grammar of each report.
  module LocalReviewReportIdentity
    ROUND_REFERENCE = /\Around:([1-9]\d*)\z/

    module_function

    # An explicit round number must be in the selected set. Otherwise compare using each
    # report's format, so an exact current label cannot conceal a matching legacy label.
    def round_index(rounds, indexes, reviewer)
      number = reviewer[ROUND_REFERENCE, 1]
      return indexes.find { |index| index + 1 == number.to_i } if number

      matches = indexes.select do |index|
        round = rounds.fetch(index)
        round.fetch('reviewer') == reviewer || same?(round, reviewer)
      end
      matches.first if matches.one?
    end

    def legacy?(round)
      footer = LocalReviewEvidence.attestation(LocalReviewBundle.report_text(round)) if round.key?('report')
      footer ? footer[5].nil? : round['legacy_report'] == true
    rescue SystemCallError
      round['legacy_report'] == true
    end

    def omitted_labels(keys, results)
      supplied = results.map { |result| ReviewerIdentity.result_key(result, use_invocation: false) }
      (keys.uniq - supplied).map { |legacy, reviewer| legacy ? "#{reviewer} (legacy)" : reviewer }
    end

    # New review launches always produce a current footer. A legacy provider and a current
    # CLI may share a spelling without identifying the same reviewer.
    def same?(round, reviewer, current_only: false)
      return false unless round.key?('report')

      report = LocalReviewBundle.report_text(round)
      footer = report.match(LocalReviewEvidence::ATTESTATION) if report.valid_encoding?
      return false if current_only && !footer&.[](5)

      LocalReviewEvidence.footer_identity(footer, round.fetch('reviewer')) ==
        LocalReviewEvidence.footer_identity(footer, reviewer)
    rescue Shaka::Error, SystemCallError
      false
    end
  end
end
