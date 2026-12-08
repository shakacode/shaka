# frozen_string_literal: true

require_relative '../reviewer_selection'

module Shaka
  class Doctor
    # Matches `--reviewer` flags to configured entries for the startup probe.
    module ReviewerProbeSelection
      module_function

      def select(entries, reviewers)
        return entries unless reviewers

        matches = reviewers.to_h do |identity|
          [identity, ReviewerSelection.configured_entry(entries, identity, qualified_exact: true)]
        end
        missing = matches.select { |_, entry| entry.nil? }.keys
        raise Shaka::Error, "Probe reviewers not configured: #{missing.join(', ')}" unless missing.empty?

        reviewers.map { |identity| matches.fetch(identity) }
      end
    end
  end
end
