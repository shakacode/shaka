# frozen_string_literal: true

require_relative 'public_triage'
require_relative '../publication/local_review_public_model'

module Shaka
  # Renders each superseded triage record as one line: when and by whom it was recorded, and each
  # field that changed after it. The private ledger keeps every record in full.
  class LocalReviewTriageChanges
    # A line shortened to fit the comment keeps these one-word values and names the rest.
    SHORT = %w[class disposition].freeze

    def initialize(rounds, links)
      @rounds = rounds
      @links = links
      @public_model = LocalReviewPublicModel.for_rounds(rounds)
    end

    def section
      entries = @rounds.flat_map do |round|
        earlier = LocalReviewBundle.earlier_findings(round)
        changes = LocalReviewPublicTriage.changes(earlier, round.fetch('findings', []))
        changes.map do |old, new, fields, time|
          values = [round, @public_model.finding(old), @public_model.finding(new), fields]
          LocalReviewHistoryEntry.new(line(*values), line(*values, short: true), time)
        end
      end
      LocalReviewHistorySection.new('### Triage changes', 'triage changes', entries) unless entries.empty?
    end

    private

    def line(round, old, new, fields, short: false)
      head = round.fetch('head')
      commit = @links ? @links.commit(head) : head[0, 7]
      shown = short ? fields & SHORT : fields
      reviewer = @public_model.identity(round.fetch('reviewer'))
      "- #{literal(old.fetch('id'))} · #{literal(reviewer)} · #{commit}#{recorded(old)}: " \
        "#{body(old, new, fields, shown)}#{withheld(old)}"
    end

    def body(old, new, fields, shown)
      rest = fields - shown
      return differences(old, new, shown) if rest.empty?

      named = "changed: #{rest.join(', ')} (values in the private ledger)"
      shown.empty? ? named : "#{differences(old, new, shown)}; also #{named}"
    end

    def recorded(old)
      values = [old['recorded_at'], old['by']].compact.map { |value| literal(LocalReviewPublicTriage.text(value)) }
      values.empty? ? '' : " · was recorded #{values.join(' by ')}"
    end

    # An absent value reads (none), outside any code span, so it differs from the text none.
    def differences(old, new, fields)
      return "disposition: #{quoted(old['disposition'])} → absent from the next triage" unless new
      return 'recorded again with no change' if fields.empty?

      fields.map { |key| "#{key}: #{quoted(old[key])} → #{quoted(new[key])}" }.join('; ')
    end

    def withheld(old) = old['unpublished_metadata'] ? ' · some earlier fields stay in the private ledger' : ''

    def quoted(value) = value.nil? ? '(none)' : LocalReviewPublicTriage.code(value)

    def literal(value) = LocalReviewPublicTriage.literal(value)
  end
end
