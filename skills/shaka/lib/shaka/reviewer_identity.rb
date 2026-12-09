# frozen_string_literal: true

require_relative 'error'

module Shaka
  # A reviewer's identity is `cli[/model][#effort]`: the CLI that runs the review, the model
  # it runs when the entry names one, and the effort when one is set or overridden. The model
  # provider follows the CLI (`claude` is Anthropic's), or the model's `provider/name` prefix
  # for a CLI that runs models from several providers. A task's effort override, or a model or
  # effort change in configuration, runs a different identity.
  module ReviewerIdentity
    # The CLIs Shaka can launch today; `opencode` joins them once it can run reviews.
    CLIS = %w[claude codex grok agy openrouter].freeze
    COMPANIES = { 'claude' => 'anthropic', 'codex' => 'openai', 'grok' => 'xai', 'agy' => 'google',
                  'openrouter' => 'deepseek' }.freeze
    # Historical CLI names still resolve to their provider when carried forward in --implementer,
    # without becoming a supported or runnable reviewer CLI.
    PROVIDER_ALIASES = { 'gemini' => 'google' }.freeze
    ATTESTING_CLIS = (CLIS + PROVIDER_ALIASES.keys).freeze
    LEGACY_PART = %r{\A[^[:space:]/]+(?: [^[:space:]/]+)*\z}
    MODEL_PATTERN = %r{\A[^[:space:]#/]+(?:/[^[:space:]#/]+)*\z}
    EFFORT_PATTERN = %r{\A[^[:space:]#/]+\z}

    # Splits on the first `/` and the last `#`: a model may itself hold a `/`, as an OpenRouter
    # `provider/name` model does, while no part may hold a `#` and no separator may dangle.
    def self.parse(text)
      source = text.to_s
      identity, hash, effort = source.rpartition('#')
      identity = source if hash.empty?
      cli, slash, model = identity.partition('/')
      parts = { 'cli' => cli.strip, 'model' => slash.empty? ? nil : model.strip,
                'effort' => hash.empty? ? nil : effort.strip }.compact
      raise Error, "Reviewer identity must be CLI[/MODEL][#EFFORT]: #{text}" unless valid?(parts)

      parts
    end

    # The canonical `cli[/model][#effort]` identity of a parsed flag or a configured entry.
    def self.identity(entry)
      [entry['cli'], ("/#{entry['model']}" if filled?(entry['model'])),
       ("##{entry['effort']}" if filled?(entry['effort']))].compact.join
    end

    # The folded identity one callsite compares with another's.
    def self.normalize(text) = identity(parse(text)).downcase

    def self.canonical(text)
      entry = parse(text)
      identity(entry.merge('cli' => fold(entry['cli'])))
    end

    # The CLI an identity string runs, downcased: the part before the first `/` or `#`.
    # Lenient on purpose, so availability checks keep working on identities validation refused.
    def self.cli_of(text) = text.to_s.split(%r{[/#]}).first.to_s.strip.downcase

    # The model provider behind a parsed flag or a configured entry: the CLI's provider, or the
    # model's `provider/name` prefix for a CLI that runs models from several providers. A bare
    # provider name in the CLI position names that provider, so an old `provider/model`
    # implementer still compares by the provider that wrote the change.
    def self.company(entry)
      cli = fold(entry['cli'])
      return COMPANIES.fetch(cli) if COMPANIES.key?(cli)
      return PROVIDER_ALIASES.fetch(cli) if PROVIDER_ALIASES.key?(cli)
      return cli if company?(cli)

      model = fold(entry['model'])
      model.split('/').first if model.include?('/')
    end

    # The model provider behind an identity string such as `opencode/anthropic/model#high`.
    def self.company_of(identity) = company(parse(identity))

    def self.attestation_provider(entry) = company(entry) || 'UNKNOWN'

    def self.legacy?(identity)
      # An unrecognized host needs a provider-qualified model (three segments) to attest in v2.
      return false unless legacy_shape?(identity)

      parts = legacy_parts(identity)
      parts.any? { |part| part.include?(' ') } || !ATTESTING_CLIS.include?(fold(parts.first))
    end

    def self.legacy_shape?(identity)
      parts = legacy_parts(identity)
      parts.size == 2 && parts.all? { |part| part.match?(LEGACY_PART) }
    end

    def self.legacy_identity(identity) = legacy_parts(identity).join('/').downcase

    def self.attestation_identity(text) = legacy?(text) ? legacy_identity(text) : canonical(text)

    def self.same_attestation?(left, right) = attestation_identity(left) == attestation_identity(right)

    def self.attested_company(identity)
      return company_of(identity) unless legacy?(identity)

      fold(identity.partition('/').first.strip)[/\A[a-z0-9_.-]+\z/]
    end

    # Whether an unavailable or not-set-up identity excludes a configured entry: the same CLI,
    # and for model and effort each, a named value matches or the entry leaves it unset. A
    # task's effort override, or a model the task alone sets, runs a different identity but
    # still excludes the entry it ran; naming a bare CLI does not exclude entries that name
    # more.
    def self.same?(named, entry)
      fold(named['cli']) == fold(entry['cli']) && part_match?(named['model'], entry['model']) &&
        part_match?(named['effort'], entry['effort'])
    end

    def self.excluded?(named, entry, configured)
      exact = invocation_key(named)
      return true if invocation_key(entry) == exact
      return false if configured.any? { |candidate| invocation_key(candidate) == exact }

      same?(named, entry)
    end

    def self.invocation_key(entry, effort: entry['effort'])
      identity(entry.merge('cli' => fold(entry['cli']), 'effort' => effort))
    end

    # A retry can supply the preset name and exact invocation from the same failure. The
    # invocation alone rules out a host fallback, while the alias still excludes the preset.
    def self.unavailable_hosts(presets, unavailable, invocations)
      keys = presets.map { |entry| invocation_key(entry) }
      failures = invocations.map { |invocation| parse(invocation) }
      unavailable.reject do |entry|
        keys.include?(invocation_key(entry)) && failures.any? { |failure| resolve?(entry, failure) }
      end
    end

    # Whether a task-named identity resolves to a configured entry: the same CLI, with an
    # unset model or effort on either side adopting the other's value. Naming a bare CLI
    # resolves to the entry that names its model and effort.
    def self.resolve?(named, entry)
      fold(named['cli']) == fold(entry['cli']) && either_match?(named['model'], entry['model']) &&
        either_match?(named['effort'], entry['effort'])
    end

    def self.valid?(parts)
      valid_cli?(parts['cli']) && valid_model?(parts['model']) && valid_effort?(parts['effort'])
    end

    def self.valid_cli?(value) = value.is_a?(String) && value.match?(%r{\A[^[:space:]#/]+\z})

    def self.valid_model?(value)
      return true if value.nil?

      value.match?(MODEL_PATTERN)
    end

    def self.valid_effort?(value) = value.nil? || value.match?(EFFORT_PATTERN)

    def self.part_match?(named, configured)
      return configured.nil? if named.nil?

      configured.nil? || named == configured
    end

    def self.either_match?(left, right) = left.nil? || right.nil? || left == right

    def self.filled?(value) = value.is_a?(String) && !value.strip.empty?

    def self.company?(name) = COMPANIES.value?(name)

    def self.fold(value) = value.to_s.downcase

    def self.legacy_parts(identity) = identity.to_s.split('/', -1).map(&:strip)

    private_class_method :valid?, :valid_cli?, :valid_model?, :valid_effort?, :part_match?, :either_match?,
                         :filled?, :company?, :fold, :legacy_parts
  end
end
