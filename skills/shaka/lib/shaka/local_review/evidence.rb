# frozen_string_literal: true

require_relative '../reviewer_identity'

module Shaka
  # Shared commit and reviewer attestation checks for both evidence paths.
  module LocalReviewEvidence
    SHA = /\A[0-9a-f]{40}\z/
    # The effort and finding count an attestation closes with, and the company it names: the
    # identity no longer carries the company, so the attestation carries it as its own field.
    CLOSING = /EFFORT (\S+) FINDINGS (\d+)(?: PROVIDER (\S+))?\s*\z/
    ATTESTATION = /(?:\A|\n)REVIEWED ([0-9a-f]{40}) BY ([^\n]+?) EFFORT (\S+) FINDINGS (\d+)(?: PROVIDER (\S+))?\s*\z/
    V2_HEADER = Regexp.new('\A(?:<!-- shaka:reply:local-[^\r\n]* -->\r?\n)?# Local Adversarial Review\r?\n\r?\n' \
                           '<!-- shaka:local-reviewers [^\r\n]+ PROVIDERS [^\r\n]* -->\r?\n').freeze

    # A main review comment's header down to its Outcome line. Anchored at the start so no report,
    # and no continuation comment of earlier reports, can write or restate that line.
    OUTCOME = Regexp.new('\A(?:<!-- shaka:reply:[^\n]* -->\n)?# Local Adversarial Review\n\n' \
                         '<!-- shaka:local-reviewers [^\n]* -->\n\n' \
                         '\*\*Reviewed revision:\*\* [^\n]*\n\n\*\*Outcome:\*\* ([^\n]*)$').freeze

    # How many findings a published review says need attention, or nil when body is not a main review comment.
    def self.pending_count(body)
      # GitHub's web editor stores CRLF, and the attestation that goes with this line tolerates it.
      outcome = body.gsub("\r\n", "\n")[OUTCOME, 1]
      outcome && outcome[/\A(\d+) findings? needs? attention/, 1].to_i
    end

    # Every consumer of a published footer uses the same grammar, including retained v1 evidence.
    def self.attestation(body)
      return unless body.valid_encoding?

      match = body.match(ATTESTATION)
      return unless match

      head, reviewer = match.captures
      match if valid?(body, head:, reviewer:, legacy: !V2_HEADER.match?(body))
    end

    def self.valid?(text, head:, reviewer:, effort: nil, legacy: false)
      return false unless text.valid_encoding?

      closing = attestation_prefix(head, reviewer, embedded_effort(reviewer, effort))
      return true if legacy && ReviewerIdentity.legacy?(reviewer) && text.match?(Regexp.new("#{closing}\\s*\\z"))

      pattern = Regexp.new("#{closing} PROVIDER (\\S+)\\s*\\z")
      provider = text[pattern, 1]
      !provider.nil? && ReviewerIdentity.provider_matches?(reviewer, provider)
    rescue Shaka::Error
      false
    end

    def self.embedded_effort(reviewer, supplied)
      return supplied if ReviewerIdentity.legacy?(reviewer)

      embedded = ReviewerIdentity.parse(reviewer)['effort']
      raise Error, 'Attestation effort conflicts with reviewer identity' if supplied && embedded && supplied != embedded

      supplied || embedded
    end

    def self.attestation_prefix(head, reviewer, effort)
      expected_effort = effort ? Regexp.escape(effort) : '\S+'
      identity = reviewer_pattern(reviewer)
      "(?:\\A|\\n)REVIEWED #{Regexp.escape(head)} BY #{identity} EFFORT #{expected_effort} FINDINGS \\d+"
    end

    def self.reviewer_pattern(reviewer)
      return "(?i:#{Regexp.escape(reviewer)})" if ReviewerIdentity.legacy?(reviewer)

      entry = ReviewerIdentity.parse(reviewer)
      cli = entry.fetch('cli')
      settings = ReviewerIdentity.identity(entry).delete_prefix(cli)
      "(?i:#{Regexp.escape(cli)})#{Regexp.escape(settings)}"
    end
    private_class_method :attestation_prefix, :reviewer_pattern, :embedded_effort
  end
end
