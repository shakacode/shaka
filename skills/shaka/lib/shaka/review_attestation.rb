# frozen_string_literal: true

require_relative 'error'
require_relative 'reviewer_selection'

module Shaka
  # Writes and reads the closing REVIEWED line of a local review report and the shaka:local-reviewers
  # marker under a review comment's title. The packaged Claude workflow reads both with jq;
  # test/fixtures/review_evidence.yml records the readings every reader must share.
  module ReviewAttestation
    # Only a report's last non-blank line can match, so a quoted or earlier line never counts.
    LINE = /(?:\A|\n)REVIEWED ([0-9a-f]{40}) BY ([^\n]+?) EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # The effort and count a report closes with, read where the whole line was already checked.
    CLOSING = /EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # How a prompt or refusal names the line it expects.
    FORMAT = 'REVIEWED <head> BY <provider>/<family> EFFORT <effort> FINDINGS <n>'
    # The marker line in a header pattern; the hosted workflow reads which reviewers it names.
    MARKER = '<!-- shaka:local-reviewers [^\n]* -->'

    # What a closing line claims. `line` is the line itself without surrounding whitespace.
    Reading = Data.define(:line, :head, :reviewer, :effort, :findings)

    def self.read(text)
      found = text.to_s.match(LINE)
      found && Reading.new(line: found[0].strip, head: found[1], reviewer: found[2], effort: found[3],
                           findings: found[4].to_i)
    end

    # A reading whose reviewer is a PROVIDER/FAMILY identity, the only kind merge evidence counts.
    def self.read_identified(text)
      reading = read(text)
      reading if reading && identity?(reading.reviewer)
    end

    def self.identity?(reviewer)
      ReviewerSelection.parse(reviewer)
      true
    rescue Error
      false
    end

    # Whether text closes with the line for head and reviewer. Reviewer case folds because review-prompt
    # keeps the given spelling; effort, when given, must match exactly. Regexp folding, unlike casecmp?,
    # never matches one ligature against a different one.
    def self.closes?(text, head:, reviewer:, effort: nil)
      return false unless text.valid_encoding?

      reading = read(text)
      !reading.nil? && reading.head == head && reading.reviewer.match?(/\A(?i:#{Regexp.escape(reviewer)})\z/) &&
        (effort.nil? || reading.effort == effort)
    end

    # The effort and count text a report ends with, as written, or nil.
    def self.closing(text) = text.match(CLOSING)&.captures

    def self.line(head:, reviewer:, effort:, findings:)
      "#{opening(head, reviewer)} EFFORT #{effort} FINDINGS #{findings}"
    end

    # The start of the line, for a refusal that names whose line is missing.
    def self.opening(head, reviewer) = "REVIEWED #{head} BY #{reviewer}"

    def self.marker(head, reviewers) = "<!-- shaka:local-reviewers #{head} #{reviewers.join(' ')} -->"
  end
end
