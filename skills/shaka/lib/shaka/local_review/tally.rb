# frozen_string_literal: true

require 'json'
require_relative '../review_attestation'
require_relative 'evidence'
require_relative 'finding'
require_relative 'summary'

module Shaka
  # The totals of one review loop, written into its published comment so a description can show them later,
  # when the ledger that produced them may be gone.
  module LocalReviewTally
    # Directly after the Outcome line, inside the header LocalReviewEvidence anchors, so no reviewer's report
    # further down can supply totals.
    COMMENT = /#{LocalReviewEvidence::OUTCOME.source}\n\n<!-- shaka:review-tally (\{[^\n]*\}) -->$/
    # What LocalReviewSummary#cost writes for a known cost.
    COST = /\A<?\$[\d,]+(?:\.\d+)?\+? (?:estimated|cost|API-equivalent estimate)(?: \(partial\))?\z/

    module_function

    # A main review comment's body with the totals line added after its Outcome line.
    def insert(body, tally) = body.sub(LocalReviewEvidence::OUTCOME) { |header| "#{header}\n\n#{tally}" }

    def marker(rounds) = "<!-- shaka:review-tally #{JSON.generate(totals(rounds))} -->"

    # Commits, as the comment's own Commits reviewed line counts them; its rounds count each reviewer apart. A
    # finding counts once however many reviewers or commits it came from, under its latest disposition.
    def totals(rounds)
      { 'commits' => rounds.map(&:head).uniq.size,
        'reviewers' => rounds.map { ReviewAttestation.key(it.reviewer) }.uniq.size,
        'findings' => outcomes(rounds.flat_map(&:findings)),
        'cost' => LocalReviewSummary.new(rounds).cost[COST] }.compact
    end

    # Open findings lead, then fixed ones, whatever order the ledger recorded them in.
    def outcomes(findings)
      counts = findings.to_h { |finding| [finding.id, finding.disposition] }.values.tally
      counts.slice(*LocalReviewFinding::DISPOSITIONS)
    end

    # The totals in a main review comment, or nil for a comment published without them.
    def read(body)
      text = body.to_s.gsub("\r\n", "\n")
      tally = JSON.parse(text[COMMENT, 2] || 'null')
      return unless valid?(tally)

      tally.slice('commits', 'reviewers', 'findings', 'cost')
           .merge('pending' => LocalReviewEvidence.pending_count(text), 'head' => ReviewAttestation.read(text)&.head)
    rescue JSON::ParserError
      nil
    end

    def valid?(tally)
      return false unless tally.is_a?(Hash) && tally['findings'].is_a?(Hash)

      findings = tally['findings']
      counts = [tally['commits'], tally['reviewers'], *findings.values]
      counts.all? { it.is_a?(Integer) && it.positive? } && known?(findings.keys) && cost?(tally['cost'])
    end

    def known?(dispositions) = (dispositions - LocalReviewFinding::DISPOSITIONS).empty?
    def cost?(text) = text.nil? || (text.is_a?(String) && text.match?(COST))

    private_class_method :totals, :outcomes, :valid?, :known?, :cost?
  end
end
