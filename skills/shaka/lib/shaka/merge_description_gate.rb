# frozen_string_literal: true

require_relative 'decision_labels'
require_relative 'error'
require_relative 'publication/managed_region'
require_relative 'publication/merge_warning_region'

module Shaka
  # Refuses merge-readiness when the PR description still carries a merge warning banner,
  # an open Decisions to make section, or malformed Shaka region markers.
  module MergeDescriptionGate
    WARNING_PRESENT = 'PR description still carries a merge warning banner; settle the checkpoint or remove the ' \
                      'warning before merging.'
    WARNING_MALFORMED = 'PR description has malformed merge warning markers; repair them before merging.'
    OPEN_DECISIONS = 'PR description still lists open Decisions to make; publish `decisions: []` once answered.'
    MALFORMED_REGION = 'PR description has malformed Shaka managed-region markers; repair them before merging.'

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

    # Fails closed on damaged Shaka region markers so an extra or missing marker cannot hide open decisions.
    def decisions_blocker(body)
      text = normalize(body)
      region = Publishing.managed_region(text)
      return OPEN_DECISIONS if region && DecisionLabels.asks_for_decisions?(region)

      MALFORMED_REGION if region.nil? && region_markers?(text)
    end

    def region_markers?(text)
      unwrapped = Publishing.without_archive_guard(text)
      unwrapped.include?(Publishing::OPEN_MARK) || unwrapped.include?(Publishing::CLOSE_MARK)
    end

    def normalize(body) = body.to_s.gsub("\r\n", "\n")

    private_class_method :region_markers?, :normalize
  end
end
