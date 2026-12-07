# frozen_string_literal: true

require_relative 'decision_labels'
require_relative 'error'
require_relative 'publication/managed_region'
require_relative 'publication/merge_warning_region'

module Shaka
  # Refuses merge-readiness when the PR description still carries a merge warning banner
  # or an open Decisions to make section.
  module MergeDescriptionGate
    WARNING_PRESENT = 'PR description still carries a merge warning banner; settle the checkpoint before merging.'
    WARNING_MALFORMED = 'PR description has malformed merge warning markers; repair them before merging.'
    OPEN_DECISIONS = 'PR description still lists open Decisions to make; publish `decisions: []` once answered.'

    module_function

    def verify!(body)
      problems = blockers(body)
      return if problems.empty?

      raise Error, problems.join(' ')
    end

    def blockers(body)
      [warning_blocker(body), decisions_blocker(body)].compact
    end

    def warning_blocker(body)
      WARNING_PRESENT if MergeWarningRegion.present?(normalize(body))
    rescue Error
      WARNING_MALFORMED
    end

    def decisions_blocker(body)
      OPEN_DECISIONS if DecisionLabels.asks_for_decisions?(Publishing.managed_region(normalize(body)).to_s)
    end

    def normalize(body) = body.to_s.gsub("\r\n", "\n")

    private_class_method :normalize
  end
end
