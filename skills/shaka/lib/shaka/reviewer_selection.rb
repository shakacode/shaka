# frozen_string_literal: true

require_relative 'error'

module Shaka
  # Chooses which local reviewers to run on one head.
  #
  # What makes a review adversarial is the context, not the model: a fresh session that did not
  # produce the change reviews it honestly, even when it runs the model that wrote it. So there is
  # no disqualifying identity here and no blocker. A different provider is preferred because
  # different providers notice different things, and the implementation model in a fresh context is
  # an ordinary answer when no other is available. When a round runs several reviewers, the first
  # still prefers a different provider and the rest follow the maintainer's list order.
  class ReviewerSelection
    IDENTITY = %w[provider model_family].freeze
    TOOL = 'tool'
    # A settings entry names only the tool Shaka launches; each tool reaches one provider.
    TOOLS = { 'codex' => 'openai', 'claude' => 'anthropic', 'grok' => 'xai', 'openrouter' => 'deepseek',
              'gemini' => 'google' }.freeze
    SUPPORTED_REVIEWERS = TOOLS.map { |tool, provider| "#{provider}/#{tool}" }.freeze
    AVAILABLE = 'available'
    UNAVAILABLE = 'unavailable'
    NOT_SET_UP = 'not set up on this machine'
    SAME_PROVIDER = 'same provider as the implementation'
    NOTES = {
      'different_provider' => 'Run %s: a provider that did not implement this.',
      'same_provider' => 'Run %s: no other provider is available, and its context is still fresh.',
      'same_model' => 'No listed reviewer is available. Run %s in a fresh context, which is a ' \
                      'valid review, and the GitHub reviews still run on the pushed branch.'
    }.freeze

    def self.parse(text)
      provider, family, extra = text.to_s.split('/', -1)
      parts = [provider, family]
      valid = extra.nil? && parts.all? do |part|
        part.is_a?(String) && part.strip.match?(/\A[^[:space:]]+(?: [^[:space:]]+)*\z/)
      end
      raise Error, "Reviewer identity must be PROVIDER/MODEL_FAMILY: #{text}" unless valid

      { 'provider' => provider.strip, 'model_family' => family.strip }
    end

    # The PROVIDER/MODEL_FAMILY identity a settings entry's tool implies, or nil for a tool Shaka
    # cannot launch, which only a read the schema has not checked can see.
    def self.configured_id(entry)
      provider = TOOLS[entry[TOOL]]
      provider && "#{provider}/#{entry[TOOL]}"
    end

    # A settings entry with that identity's components, as selection compares them.
    def self.configured(entry) = entry.merge(parse(configured_id(entry)))

    # not_set_up lists reviewers whose CLI or API key this machine lacks; they are skipped like
    # unavailable ones but reported under their own reason so the gap stays visible.
    def initialize(reviewers:, implementers:, unavailable: [], not_set_up: [], count: 1)
      @reviewers = reviewers || []
      @implementers = implementers
      @unavailable = unavailable
      @not_set_up = not_set_up
      @count = count
    end

    def call
      raise Error, 'At least one implementer identity is required.' if @implementers.empty?
      raise Error, 'The reviewer count must be at least 1.' unless @count.is_a?(Integer) && @count.positive?

      reasons = @reviewers.map { |entry| [entry, reason(entry)] }
      selected = pick(reasons)
      verdict(selected, reasons)
    end

    private

    # Prefer a provider that did not implement the change; otherwise any available entry will do.
    def pick(reasons)
      [AVAILABLE, SAME_PROVIDER].each do |wanted|
        found = reasons.find { |_, why| why == wanted }
        return found.first if found
      end
      nil
    end

    def reason(entry)
      return UNAVAILABLE if unavailable?(entry)
      return NOT_SET_UP if listed?(@not_set_up, entry)
      return SAME_PROVIDER if providers.include?(fold(entry['provider']))

      AVAILABLE
    end

    def verdict(selected, reasons)
      outcome = outcome_for(selected, reasons)
      order = run_order(selected, reasons)
      {
        'outcome' => outcome,
        'reviewer' => reviewer_for(outcome, selected),
        'reviewers' => order,
        'implementation_providers' => providers,
        'considered' => reasons.map { |entry, why| { 'reviewer' => identity(entry), 'reason' => why } },
        'note' => note(outcome, order)
      }
    end

    def outcome_for(selected, reasons)
      return reasons.assoc(selected).last == AVAILABLE ? 'different_provider' : 'same_provider' if selected

      # A failed implementation-model CLI does not rule out a fresh host context.
      'same_model'
    end

    # The preferred reviewer first, then other available entries in list order up to the count.
    def run_order(selected, reasons)
      return [implementer] unless selected

      others = reasons.reject { |entry, why| entry.equal?(selected) || [UNAVAILABLE, NOT_SET_UP].include?(why) }
      others = others.map(&:first)
      [selected, *others].first(@count).map { |entry| identity(entry) }
    end

    def reviewer_for(outcome, selected)
      return identity(selected) if selected
      return implementer if outcome == 'same_model'

      nil
    end

    # Prefer an implementer with a working CLI; any implementer can still review in a fresh host context.
    def available_implementer = @implementers.find { |entry| !unavailable?(entry) }

    # A note naming only the first reviewer reads as the whole round, so it names the rest too.
    def note(outcome, order)
      template = NOTES.fetch(outcome)
      text = template.include?('%s') ? format(template, order.first) : template
      rest = order.drop(1)
      return text if rest.empty?

      "#{text} Also run #{rest.join(', ')} on the same commit: this round needs #{order.size} reviews."
    end

    def unavailable?(entry) = listed?(@unavailable, entry)

    def listed?(list, entry) = list.any? { |blocked| key(blocked) == key(entry) }

    # Compare components and fold case: an identity read from display metadata may be spelled
    # differently than the seam spells it, and a miss would pick a less preferred reviewer.
    def key(entry) = entry.values_at(*IDENTITY).map { |part| fold(part) }

    def fold(value) = value.to_s.downcase

    def providers = @providers ||= @implementers.map { |entry| fold(entry['provider']) }.uniq

    def implementer = identity(available_implementer || @implementers.first)

    def identity(entry) = entry.values_at(*IDENTITY).join('/')
  end
end
