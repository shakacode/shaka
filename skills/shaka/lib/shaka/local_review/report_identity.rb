# frozen_string_literal: true

require 'digest'
require_relative 'bundle'
require_relative 'evidence'

module Shaka
  # Matches completed ledger entries using the identity grammar of each report.
  module LocalReviewReportIdentity
    ROUND_REFERENCE = /\Around:([1-9]\d*)\z/

    module_function

    def round_index(rounds, indexes, reviewer)
      matches = round_indexes(rounds, indexes, reviewer)
      matches.first if matches.one?
    end

    # An explicit round number must be in the selected set. Otherwise compare using each
    # report's format, so an exact current label cannot conceal a matching legacy label.
    def round_indexes(rounds, indexes, reviewer)
      number = reviewer[ROUND_REFERENCE, 1]
      return indexes.select { |index| index + 1 == number.to_i } if number

      indexes.select do |index|
        round = rounds.fetch(index)
        round.fetch('reviewer') == reviewer || same?(round, reviewer)
      end
    end

    def legacy?(round)
      report = verified_report(round) if round.key?('report')
      footer = LocalReviewEvidence.attestation(report) if report
      footer ? footer[5].nil? : round['legacy_report'] == true
    rescue SystemCallError
      round['legacy_report'] == true
    end

    def verified_report(round)
      report = LocalReviewBundle.report_text(round)
      digest = round['report_sha256']
      verified = digest ? Digest::SHA256.hexdigest(report) == digest : round['legacy_report'] == true
      report if verified
    end

    def omitted_labels(keys, results)
      supplied = results.map { |result| ReviewerIdentity.result_key(result, use_invocation: false) }
      (keys.uniq - supplied).map { |legacy, reviewer| legacy ? "#{reviewer} (legacy)" : reviewer }
    end

    # Preserve the ledger's duplicate guard when a current report goes missing. A report with
    # known legacy provenance does not block a current reviewer with the same label.
    def current_invocation?(round, reviewer)
      !legacy?(round) && current_label?(round, reviewer)
    end

    def same?(round, reviewer)
      return current_label?(round, reviewer) unless legacy?(round)

      ReviewerIdentity.legacy_identity(round.fetch('reviewer')) == ReviewerIdentity.legacy_identity(reviewer)
    end

    def current_label?(round, reviewer)
      ReviewerIdentity.canonical(round.fetch('reviewer')) == ReviewerIdentity.canonical(reviewer)
    rescue Shaka::Error
      false
    end
  end
end
