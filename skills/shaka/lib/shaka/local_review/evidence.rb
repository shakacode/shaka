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
      match if match && valid_footer?(match, match[2], nil, true)
    end

    def self.valid?(text, head:, reviewer:, effort: nil, legacy: false)
      return false unless text.valid_encoding?

      match = text.match(ATTESTATION)
      return false unless match && match[1] == head

      valid_footer?(match, reviewer, effort, legacy)
    end

    def self.report_identity(text, reviewer)
      footer = text.match(ATTESTATION) if text.valid_encoding?
      footer_identity(footer, reviewer)
    end

    def self.footer_identity(footer, reviewer)
      return ReviewerIdentity.canonical(reviewer) if footer && footer[5]

      ReviewerIdentity.legacy_identity(reviewer)
    end

    # A v2 report may put its effort only after EFFORT or also embed it in BY.
    # Both spellings identify the same invocation. Call after validating the footer.
    def self.invocation(text, reviewer)
      effort, _, provider = text.match(CLOSING).captures
      return reviewer unless provider

      ReviewerIdentity.invocation_key(ReviewerIdentity.parse(reviewer), effort: (effort unless effort == 'UNKNOWN'))
    end

    # Legacy and current reports have independent invocation namespaces. Call after validation.
    def self.invocation_identity(text, reviewer)
      return [:current, invocation(text, reviewer)] if text.match(CLOSING)[3]

      [:legacy, ReviewerIdentity.legacy_identity(reviewer)]
    end

    # A retained v1 footer names its literal provider before the slash. A v2 footer
    # carries it separately, so historical provider names never turn into CLI aliases.
    def self.provider(attestation)
      written = attestation[5]
      return written.casecmp?('UNKNOWN') ? nil : written.downcase if written

      attestation[2].partition('/').first.strip.downcase[/\A[a-z0-9_.-]+\z/]
    end

    def self.valid_footer?(match, reviewer, effort, legacy)
      _, written, actual_effort, _, provider = match.captures
      return false if effort && effort != actual_effort
      return v2_footer?(written, reviewer, actual_effort, provider) if provider

      legacy && v1_footer?(match, reviewer)
    rescue Shaka::Error
      false
    end

    def self.v1_footer?(match, reviewer)
      !V2_HEADER.match?(match.string) &&
        ReviewerIdentity.legacy_shape?(match[2]) &&
        ReviewerIdentity.legacy_identity(match[2]) == ReviewerIdentity.legacy_identity(reviewer)
    end

    def self.v2_footer?(written, reviewer, effort, provider)
      entry = ReviewerIdentity.parse(written)
      ReviewerIdentity.identity(entry) == written &&
        ReviewerIdentity.invocation_key(entry) == ReviewerIdentity.canonical(reviewer) &&
        effort.match?(ReviewerIdentity::EFFORT_PATTERN) &&
        entry.fetch('effort', effort) == effort &&
        ReviewerIdentity.attestation_provider(entry).casecmp?(provider)
    end
    private_class_method :valid_footer?, :v1_footer?, :v2_footer?
  end
end
