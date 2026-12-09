# frozen_string_literal: true

require_relative 'error'
require_relative 'reviewer_identity'

module Shaka
  # Resolves a user-selected reviewer to the preset that supplies its prompt and defaults.
  module ReviewerPresetSelection
    def self.configured_entry(entries, identity)
      named = ReviewerIdentity.parse(identity)
      key = ReviewerIdentity.invocation_key(named)
      exact = entries.find { |entry| ReviewerIdentity.invocation_key(entry) == key }
      return exact if exact

      return effort_override_entry(entries, named) if named['effort']

      entries.find { |entry| ReviewerIdentity.resolve?(named, entry) }
    end

    # Several presets for one model need an explicit preset name and a separate effort override.
    def self.effort_override_entry(entries, named)
      candidates = model_candidates(entries, named.except('effort'))
      same_effort = candidates.select { |entry| entry['effort'] == named['effort'] }
      matches = same_effort.empty? ? candidates : same_effort
      return matches.first if matches.size <= 1

      raise Error, 'Several presets match this model. Select the exact preset and pass the new level with --effort.'
    end

    def self.model_candidates(entries, model)
      candidates = entries.select { |entry| ReviewerIdentity.resolve?(model, entry) }
      return candidates unless model.key?('model')

      same_model = candidates.select { |entry| entry['model'] == model['model'] }
      same_model.empty? ? candidates : same_model
    end
    private_class_method :effort_override_entry, :model_candidates
  end

  # Chooses which local reviewers to run on one head.
  #
  # What makes a review adversarial is the context, not the model: a fresh session that did not
  # produce the change reviews it honestly, even when it runs the model that wrote it. So there is
  # no disqualifying identity here and no blocker. A different model provider is preferred because
  # different providers notice different things, and the implementation model in a fresh context is
  # an ordinary answer when no other is available. When a round runs several reviewers, the first
  # still prefers a different provider and the rest follow the maintainer's list order.
  #
  # Reviewer identities read as `cli[/model][#effort]`; see ReviewerIdentity.
  class ReviewerSelection
    CLIS = ReviewerIdentity::CLIS
    COMPANIES = ReviewerIdentity::COMPANIES
    AVAILABLE = 'available'
    UNAVAILABLE = 'unavailable'
    NOT_SET_UP = 'not set up on this machine'
    SAME_PROVIDER = 'same provider as the implementation'
    NOTES = {
      'different_provider' => 'Run %s: a provider that did not implement this.',
      'same_provider' => 'Run %s: no other provider is available, and its context is still fresh.',
      'same_model' => 'No listed reviewer is available. Run %s in a fresh context, which is a valid ' \
                      'review, and the GitHub reviews still run on the pushed branch.'
    }.freeze

    def self.parse(text) = ReviewerIdentity.parse(text)
    def self.identity(entry) = ReviewerIdentity.identity(entry)
    def self.normalize(text) = ReviewerIdentity.normalize(text)
    def self.company(entry) = ReviewerIdentity.company(entry)
    def self.company_of(identity) = ReviewerIdentity.company_of(identity)
    def self.same?(named, entry) = ReviewerIdentity.same?(named, entry)
    def self.resolve?(named, entry) = ReviewerIdentity.resolve?(named, entry)
    def self.cli_of(text) = ReviewerIdentity.cli_of(text)

    def self.configured_entry(entries, identity) = ReviewerPresetSelection.configured_entry(entries, identity)

    # not_set_up lists reviewers whose CLI or API key this machine lacks; they are skipped like
    # unavailable ones but reported under their own reason so the gap stays visible.
    def initialize(reviewers:, implementers:, unavailable: [], not_set_up: [], count: 1)
      @reviewers = reviewers || []
      @implementers = implementers
      @unavailable = unavailable
      @not_set_up = not_set_up
      @count = count
    end

    def call(eligible: @reviewers, unavailable_invocations: [], excluded_presets: @unavailable)
      raise Error, 'At least one implementer identity is required.' if @implementers.empty?
      raise Error, 'The reviewer count must be at least 1.' unless @count.is_a?(Integer) && @count.positive?

      reasons = eligible.map { |entry| [entry, reason(entry, excluded_presets)] }
      selected = pick(reasons)
      verdict(selected, reasons, unavailable_invocations)
    end

    private

    # Prefer a model provider that did not implement the change; otherwise any available entry will do.
    def pick(reasons)
      [AVAILABLE, SAME_PROVIDER].each do |wanted|
        found = reasons.find { |_, why| why == wanted }
        return found.first if found
      end
      nil
    end

    def reason(entry, excluded_presets)
      return UNAVAILABLE if listed?(excluded_presets, entry)
      return NOT_SET_UP if listed?(@not_set_up, entry)
      return SAME_PROVIDER if companies.include?(self.class.company(entry))

      AVAILABLE
    end

    def verdict(selected, reasons, unavailable_invocations)
      outcome = outcome_for(selected, reasons)
      order = run_order(selected, reasons, unavailable_invocations)
      {
        'outcome' => outcome,
        'reviewer' => order.first,
        'reviewers' => order,
        'implementation_providers' => companies,
        'considered' => reasons.map { |entry, why| considered(entry, why) },
        'note' => note(outcome, order)
      }
    end

    def considered(entry, reason)
      { 'reviewer' => self.class.identity(entry), 'reason' => reason,
        'hint' => entry['hint'] }.compact
    end

    def outcome_for(selected, reasons)
      return reasons.assoc(selected).last == AVAILABLE ? 'different_provider' : 'same_provider' if selected

      # A failed implementation-model CLI does not rule out a fresh host context.
      'same_model'
    end

    # The preferred reviewer first, then other available entries in list order up to the count.
    def run_order(selected, reasons, unavailable_invocations)
      return [implementer(unavailable_invocations)] unless selected

      others = reasons.reject { |entry, why| entry.equal?(selected) || [UNAVAILABLE, NOT_SET_UP].include?(why) }
      others = others.map(&:first)
      [selected, *others].first(@count).map { |entry| self.class.identity(entry) }
    end

    # A note naming only the first reviewer reads as the whole round, so it names the rest too.
    def note(outcome, order)
      template = NOTES.fetch(outcome)
      text = template.include?('%s') ? format(template, order.first) : template
      rest = order.drop(1)
      return text if rest.empty?

      "#{text} Also run #{rest.join(', ')} on the same commit: this round needs #{order.size} reviews."
    end

    def listed?(list, entry) = list.any? { |blocked| ReviewerIdentity.excluded?(blocked, entry, @reviewers) }

    def companies = @companies ||= @implementers.filter_map { |entry| self.class.company(entry) }.uniq

    # Keep exact invocation failures separate from the configured entry's wildcard exclusion rules.
    def implementer(unavailable_invocations)
      available = @implementers.reject do |entry|
        listed?(@unavailable, entry) || unavailable_invocations.include?(ReviewerIdentity.invocation_key(entry))
      end
      ReviewerIdentity.invocation_key(preferred_implementer(available) || preferred_implementer(@implementers))
    end

    def preferred_implementer(entries) = entries.find { |entry| self.class.company(entry) } || entries.first
  end
end
