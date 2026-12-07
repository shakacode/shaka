# frozen_string_literal: true

require_relative '../reviewer_selection'

module Shaka
  class Doctor
    # Matches `--reviewer` flags to configured entries for the startup probe.
    module ReviewerProbeSelection
      module_function

      def select(entries, reviewers)
        return entries unless reviewers

        selected = reviewers.map { |identity| ReviewerSelection.parse(identity) }
        refuse_missing(selected, entries)

        selected.map { |identity| entries.find { |entry| ReviewerSelection.resolve?(identity, entry) } }
      end

      def refuse_missing(selected, entries)
        missing = selected.reject do |identity|
          entries.any? { |entry| ReviewerSelection.resolve?(identity, entry) }
        end
        return if missing.empty?

        names = missing.map { |identity| ReviewerSelection.identity(identity) }
        raise Shaka::Error, "Probe reviewers not configured: #{names.join(', ')}"
      end

      private_class_method :refuse_missing
    end
  end
end
