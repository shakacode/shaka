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

    # Commits, as the comment's own Commits reviewed line counts them; its rounds count each reviewer apart.
    def totals(rounds)
      { 'commits' => rounds.map(&:head).uniq.size,
        'reviewers' => rounds.map { ReviewAttestation.key(it.reviewer) }.uniq.size,
        **outcomes(rounds.flat_map(&:findings).group_by(&:id).values),
        'cost' => LocalReviewSummary.new(rounds).cost[COST] }.compact
    end

    # A finding counts once however many reviewers or commits it came from. One that was ever a defect or risk
    # counts under its latest disposition, as the Outcome line treats it; the rest are nits, which need no action.
    # Open findings lead, then fixed ones, whatever order the ledger recorded them in.
    def outcomes(findings)
      nits, others = findings.partition { |copies| copies.all? { |finding| finding.kind == 'nit' } }
      counts = others.map { |copies| copies.last.disposition }.tally
      { 'findings' => counts.slice(*LocalReviewFinding::DISPOSITIONS), 'nits' => nits.size }
    end

    # The totals in a main review comment, or nil for a comment published without them.
    def read(body)
      text = body.to_s.gsub("\r\n", "\n")
      tally = JSON.parse(text[COMMENT, 2] || 'null')
      return unless valid?(tally)

      tally.slice('commits', 'reviewers', 'findings', 'nits', 'cost')
           .merge('pending' => LocalReviewEvidence.pending_count(text), 'head' => ReviewAttestation.read(text)&.head)
    rescue JSON::ParserError
      nil
    end

    def valid?(tally)
      return false unless tally.is_a?(Hash) && tally['findings'].is_a?(Hash)

      commits, reviewers, findings, nits, cost = tally.values_at('commits', 'reviewers', 'findings', 'nits', 'cost')
      [commits, reviewers, *findings.values].all? { count?(it, 1) } && count?(nits, 0) &&
        known?(findings.keys) && cost?(cost)
    end

    def count?(number, least) = number.is_a?(Integer) && number >= least
    def known?(dispositions) = (dispositions - LocalReviewFinding::DISPOSITIONS).empty?
    def cost?(text) = text.nil? || (text.is_a?(String) && text.match?(COST))

    private_class_method :totals, :outcomes, :valid?, :count?, :known?, :cost?
  end
end
