# frozen_string_literal: true

require_relative 'bundle'
require_relative 'evidence'

module Shaka
  # Matches completed ledger entries using the identity grammar of each report.
  module LocalReviewReportIdentity
    ROUND_REFERENCE = /\Around:([1-9]\d*)\z/

    module_function

    # An explicit round number must be in the selected set. Otherwise prefer an exact label,
    # then compare using each report's format. A label shared by two matches is ambiguous.
    def round_index(rounds, indexes, reviewer)
      number = reviewer[ROUND_REFERENCE, 1]
      return indexes.find { |index| index + 1 == number.to_i } if number

      exact = indexes.select { |index| rounds.fetch(index).fetch('reviewer') == reviewer }
      matches = exact.empty? ? indexes.select { |index| same?(rounds.fetch(index), reviewer) } : exact
      matches.first if matches.one?
    end

    def legacy?(round)
      footer = LocalReviewEvidence.attestation(LocalReviewBundle.report_text(round)) if round.key?('report')
      footer ? footer[5].nil? : round['legacy_report'] == true
    rescue SystemCallError
      round['legacy_report'] == true
    end

    def label(reviewer, legacy:) = legacy ? "#{reviewer} (legacy)" : reviewer

    # New review launches always produce a current footer. A legacy provider and a current
    # CLI may share a spelling without identifying the same reviewer.
    def same?(round, reviewer, current_only: false)
      report = LocalReviewBundle.report_text(round)
      footer = report.match(LocalReviewEvidence::ATTESTATION) if report.valid_encoding?
      return false if current_only && !footer&.[](5)

      LocalReviewEvidence.footer_identity(footer, round.fetch('reviewer')) ==
        LocalReviewEvidence.footer_identity(footer, reviewer)
    rescue Shaka::Error
      false
    end
  end
end
