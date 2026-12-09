# frozen_string_literal: true

require_relative 'bundle'
require_relative 'evidence'

module Shaka
  # Matches completed ledger entries using the identity grammar of each report.
  module LocalReviewReportIdentity
    module_function

    # Match an exact stored reviewer first, then compare using each retained report's footer format.
    def round_index(rounds, indexes, reviewer)
      indexes.find { |index| rounds.fetch(index).fetch('reviewer') == reviewer } ||
        indexes.find { |index| same?(rounds.fetch(index), reviewer) }
    end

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
