# frozen_string_literal: true

require_relative 'continuation'
require_relative 'public_triage'

module Shaka
  # Adds public-safe decision history to the existing review disclosure.
  module LocalReviewContinuationHistory
    LOCAL_PATH = %r{(?<![\w./-])(?:~[/\x5c]|/|[A-Za-z]:[/\x5c]|\x5c).*}m

    module_function

    def section(content, links)
      entries = PublicationText.list(content['continuations'], 'review continuations').map do |entry|
        history_entry(entry, links)
      end
      return if entries.empty?

      LocalReviewHistorySection.new('### Review continuation', 'decisions', entries)
    end

    def history_entry(entry, links)
      raise Error, 'Invalid review continuation record.' unless valid?(entry)

      decision = "- After #{links.commit(entry['head'])}: **#{entry['decision']}**"
      text = entry.values_at('reason', 'tactic', 'verification').compact.map do |value|
        LocalReviewPublicTriage.code(value.to_s.sub(LOCAL_PATH, '[path]'))
      end
      LocalReviewHistoryEntry.new(([decision] + text).join(' · '), decision)
    end

    def valid?(entry)
      entry.is_a?(Hash) && LocalReviewContinuation::DECISIONS.include?(entry['decision']) &&
        entry['head'].to_s.match?(LocalReviewEvidence::SHA)
    end

    private_class_method :history_entry, :valid?
  end
end
