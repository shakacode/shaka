# frozen_string_literal: true

require 'json'
require_relative 'error'
require_relative 'repository_config/reviewer_entry'

module Shaka
  # Writes and reads the closing REVIEWED line of a local review report and the shaka:local-reviewers
  # marker under a review comment's title, and owns how reviewers are named and compared. The packaged
  # Claude workflow reads both with jq; test/fixtures/review_evidence.yml records the readings every
  # reader must share.
  module ReviewAttestation
    # Only a report's last non-blank line can match, so a quoted or earlier line never counts.
    LINE = /(?:\A|\n)REVIEWED ([0-9a-f]{40}) BY ([^\n]+?) EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # The effort and count a report closes with, read where the whole line was already checked.
    CLOSING = /EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # The labeled reviewer between BY and EFFORT. No value holds a space, so a `/` in a model is plain text.
    LABELED = %r{\A([A-Za-z0-9-]+)(?: MODEL ([^\s#]+))? PROVIDER ([^\s/]+)\z}
    # How a prompt or refusal names the line it expects.
    FORMAT = 'REVIEWED <head> BY <cli> [MODEL <model>] PROVIDER <company> EFFORT <effort> FINDINGS <n>'
    # The marker line in a header pattern; the hosted workflow reads which reviewers it names.
    MARKER = '<!-- shaka:local-reviewers [^\n]* -->'
    # How a command-line value names a reviewer.
    VALUE = 'CLI[/MODEL]'

    # One reviewer: the CLI that runs it and the model its settings name, if any. The provider is the
    # company the CLI's model comes from. Effort is never part of who reviewed.
    Reviewer = Data.define(:cli, :model, :provider) do
      def initialize(cli:, provider:, model: nil) = super

      # The command-line spelling, such as `claude/claude-sonnet-5-5` or `codex`.
      def to_s = model ? "#{cli}/#{model}" : cli

      def to_h = { 'cli' => cli, 'model' => model, 'provider' => provider }.compact
    end

    # What a closing line claims. `by` is the text between BY and EFFORT; `reviewer` is who it names,
    # or nil when that text names no reviewer.
    Reading = Data.define(:line, :head, :by, :reviewer, :effort, :findings)

    # The one comparison of two reviewers: CLI and model, folding case. A reviewer that names no model
    # is its own reviewer, not a wildcard. Lowercasing, unlike casecmp? or a case-insensitive regexp,
    # never matches one ligature against a different one.
    def self.same?(one, other) = key(one) == key(other)

    # What same? compares, for grouping reviewers.
    def self.key(reviewer) = [reviewer.cli.downcase, reviewer.model&.downcase]

    # Whether two recorded values, in any form stored accepts, name the same reviewer.
    def self.matches?(one, other)
      mine = stored(one)
      theirs = stored(other)
      !mine.nil? && !theirs.nil? && same?(mine, theirs)
    end

    # The folded CLI[/MODEL] spelling of a recorded value, for tallies and map keys; other text folds as written.
    def self.canonical(value) = stored(value)&.then { key(it).compact.join('/') } || value.to_s.downcase

    # How a recorded value reads in a message or a table: CLI[/MODEL], or the value as written.
    def self.label(value) = stored(value)&.to_s || value.to_s

    # The reviewer a review.local_review_agents entry, already normalized to its provider and model family, names.
    def self.reviewer(entry)
      provider, family = entry.values_at('provider', 'model_family')
      Reviewer.new(cli: cli_for(provider, family), model: entry['model'], provider:)
    end

    # The review.local_review_agents entry that names reviewer. An entry without a model names only a reviewer
    # without one, so `claude` never takes the settings of `claude/claude-sonnet-5-5`.
    def self.entry(entries, reviewer)
      Array(entries).grep(Hash).find do |entry|
        entry.values_at('provider', 'model_family').all?(String) && same?(self.reviewer(entry), reviewer)
      end
    end

    # The PROVIDER/FAMILY name tables keyed by a CLI's model family use, such as the reviewer settings catalog.
    def self.family(reviewer)
      pair = RepositoryConfig::ReviewerEntry::CLIS[reviewer.cli.downcase]
      pair ? pair.join('/') : "#{reviewer.provider}/#{reviewer.cli}".downcase
    end

    # A command-line value: CLI[/MODEL], split at the first `/`, naming a supported CLI.
    def self.parse(text)
      cli, model = text.to_s.split('/', 2)
      pair = RepositoryConfig::ReviewerEntry::CLIS.find { |name, _| name == cli.to_s.downcase }
      raise Error, refusal(text) unless pair && (model.nil? || model.match?(/\A[^\s#]+\z/))

      Reviewer.new(cli: pair.first, model:, provider: pair.last.first)
    end

    # A reviewer a ledger, evidence result, or rendered round recorded: its fields, the CLI[/MODEL] spelling, or the
    # PROVIDER/FAMILY spelling earlier releases stored, told apart by whether the first part names a provider. Nil
    # when the value names none.
    def self.stored(value)
      case value
      when Reviewer then value
      when Hash then from_fields(value)
      when String then (named(value) if provider?(value.split('/').first)) || parse(value)
      end
    rescue Error
      nil
    end

    def self.from_fields(value)
      Reviewer.new(**value.slice('cli', 'model', 'provider').transform_keys(&:to_sym)) if
        %w[cli provider].all? { value[it].is_a?(String) }
    end

    def self.provider?(name) = RepositoryConfig::ReviewerEntry::CLIS.values.any? { it.first == name.to_s.downcase }

    # An old PROVIDER/FAMILY value gets a pointer to its CLI.
    def self.refusal(text)
      cli = named(text.to_s)&.cli if provider?(text.to_s.split('/').first)
      return "Reviewer values name the CLI now: use #{cli} or #{cli}/MODEL instead of #{text}" if cli

      "Reviewer value must be #{VALUE}, with CLI one of " \
        "#{RepositoryConfig::ReviewerEntry::CLIS.keys.join(', ')} and no space or # in MODEL: #{text}"
    end

    def self.read(text)
      found = text.to_s.match(LINE)
      found && Reading.new(line: found[0].strip, head: found[1], by: found[2], reviewer: named(found[2]),
                           effort: found[3], findings: found[4].to_i)
    end

    # A reading that names a reviewer, the only kind merge evidence counts.
    def self.read_identified(text)
      reading = read(text)
      reading if reading&.reviewer
    end

    # Whether text closes with the line for head and reviewer, given in any form stored reads. Reviewer case
    # folds because the settings spelling may differ from a value an agent passes; effort, when given, must
    # match exactly.
    def self.closes?(text, head:, reviewer:, effort: nil)
      reading = read(text) if text.valid_encoding?
      return false unless reading && reading.head == head && (effort.nil? || reading.effort == effort)

      matches?(reading.reviewer, reviewer)
    end

    # The effort and count text a report ends with, as written, or nil.
    def self.closing(text) = text.match(CLOSING)&.captures

    def self.line(head:, reviewer:, effort:, findings:)
      "#{opening(head, reviewer)} EFFORT #{effort} FINDINGS #{findings}"
    end

    # The start of the line, for a refusal that names whose line is missing.
    def self.opening(head, reviewer)
      model = " MODEL #{reviewer.model}" if reviewer.model
      "REVIEWED #{head} BY #{reviewer.cli}#{model} PROVIDER #{reviewer.provider}"
    end

    def self.marker(head, reviewers)
      "<!-- shaka:local-reviewers #{JSON.generate('head' => head, 'reviewers' => reviewers.map(&:to_h))} -->"
    end

    # The reviewer the text between BY and EFFORT names. Earlier releases wrote PROVIDER/FAMILY, which
    # reads as that family's CLI with no model.
    def self.named(by)
      labeled = by.match(LABELED)
      return Reviewer.new(cli: labeled[1], model: labeled[2], provider: labeled[3]) if labeled
      return if by.match?(/ (?:MODEL|PROVIDER) /)

      provider, family, extra = by.split('/', -1)
      parts = [provider, family]
      return unless extra.nil? && parts.all? { it.is_a?(String) && it.match?(/\A[^[:space:]]+(?: [^[:space:]]+)*\z/) }

      Reviewer.new(cli: cli_for(provider, family), provider:)
    end

    def self.cli_for(provider, family)
      pair = [provider.to_s.downcase, family.to_s.downcase]
      RepositoryConfig::ReviewerEntry::CLIS.find { |_, known| known == pair }&.first || family
    end
    private_class_method :from_fields, :provider?, :refusal, :named, :cli_for
  end
end
