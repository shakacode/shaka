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

    def same?(round, reviewer)
      report = LocalReviewBundle.report_text(round)
      LocalReviewEvidence.report_identity(report, round.fetch('reviewer')) ==
        LocalReviewEvidence.report_identity(report, reviewer)
    rescue Shaka::Error
      false
    end
  end
end
