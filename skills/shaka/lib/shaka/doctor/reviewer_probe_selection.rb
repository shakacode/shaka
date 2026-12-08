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
          [identity, configured_entry(entries, identity)]
        end
        missing = matches.select { |_, entry| entry.nil? }.keys
        raise Shaka::Error, "Probe reviewers not configured: #{missing.join(', ')}" unless missing.empty?

        matches.values
      end

      def configured_entry(entries, identity)
        requested = ReviewerIdentity.canonical(identity)
        return ReviewerSelection.configured_entry(entries, requested) unless requested.match?(%r{[/#]})

        entries.find { |entry| ReviewerIdentity.invocation_key(entry) == requested }
      end
    end
  end
end
