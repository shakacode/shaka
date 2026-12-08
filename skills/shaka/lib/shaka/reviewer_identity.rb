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
    LEGACY_PART = %r{\A[^[:space:]/]+(?: [^[:space:]/]+)*\z}
    HOST_IDENTITIES = (CLIS + PROVIDER_ALIASES.keys + %w[cursor opencode antigravity claude-code pi]).freeze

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

    def self.required_company(entry)
      company(entry) || raise(Error, 'Name the model provider in the identity, for example cursor/openai/gpt-6.2-sol')
    end

    def self.reviewable_identity(entry)
      required_company(entry)
      identity(entry)
    end

    def self.provider_matches?(identity, provider)
      company_of(identity).to_s.casecmp?(provider)
    end

    def self.legacy?(identity)
      parts = identity.to_s.split('/', -1).map(&:strip)
      parts.size == 2 && !HOST_IDENTITIES.include?(fold(parts.first)) && parts.all? { |part| part.match?(LEGACY_PART) }
    end

    def self.attestation_identity(text) = legacy?(text) ? text : canonical(text)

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
      exact = identity(named).downcase
      return true if identity(entry).casecmp?(exact)
      return false if configured.any? { |candidate| identity(candidate).casecmp?(exact) }

      same?(named, entry)
    end

    # Selection returns configured names. If a request failed, exclude any configured name
    # that would run the same model and effort after machine fills.
    def self.unavailable_aliases(entries, unavailable, effective_keys)
      blocked = entries.select { |entry| unavailable.any? { |named| excluded?(named, entry, entries) } }
      blocked_keys = effective_keys.values_at(*blocked)
      unavailable + entries.select { |entry| blocked_keys.include?(effective_keys.fetch(entry)) }
    end

    def self.effective_keys(entries, machine)
      effective = machine ? machine.fill_all(entries) : entries
      entries.zip(effective.map { |entry| identity(entry).downcase }).to_h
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

      value.match?(%r{\A[^[:space:]#/]+(?:/[^[:space:]#/]+)*\z})
    end

    def self.valid_effort?(value) = value.nil? || value.match?(%r{\A[^[:space:]#/]+\z})

    def self.part_match?(named, configured)
      return configured.nil? if named.nil?

      configured.nil? || fold(named) == fold(configured)
    end

    def self.either_match?(left, right)
      return true if left.nil? || right.nil?

      fold(left) == fold(right)
    end

    def self.filled?(value) = value.is_a?(String) && !value.strip.empty?

    def self.company?(name) = COMPANIES.value?(name)

    def self.fold(value) = value.to_s.downcase

    private_class_method :valid?, :valid_cli?, :valid_model?, :valid_effort?, :part_match?, :either_match?,
                         :filled?, :company?, :fold
  end
end
