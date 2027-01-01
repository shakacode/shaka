# frozen_string_literal: true

require 'uri'
require_relative 'text'
require_relative 'companion_outcome'

module Shaka
  # A companion run joins the attributed skill across phases and compares its reported commit to the live head.
  class CompanionResults
    SUMMARY = 'Companion skill results'
    REQUIRED = %w[skill command checked result not_covered commit artifacts].freeze
    DISCRIMINATORS = %w[source revision].freeze
    SHA = CompanionOutcome::SHA
    # Recognize workstation roots and paths attached to flags such as -I or -L.
    LOCAL_PATH = %r{
      (?<![\w./-])(?:--?[a-zA-Z][\w-]*)?(?:file:(?://(?:localhost)?)?)?(?:
        /+(?:Users|home|private|tmp|var|Volumes|mnt|opt|root|workspaces?|etc|usr|run|srv|s?bin)/
        |[a-zA-Z]:[\\/]
      )
    }x

    # `shown` holds each skills_used record as the table shows it, with any revision kept from the pull request.
    def self.for(content, pull, shown: content['skills_used'])
      detail = new(content['companion_results'], content['skills_used'], shown, head: pull&.dig('head', 'sha')).detail
      detail ? [detail] : []
    end

    def initialize(entries, skills, shown, head:)
      @entries = PublicationText.list(entries, 'companion_results')
      @skills = PublicationText.list(skills, 'skills_used').zip(PublicationText.list(shown, 'skills_used'))
      @head = head
    end

    def detail
      return if @entries.empty?

      { 'summary' => SUMMARY, 'body' => @entries.map { |entry| render(entry) }.join("\n\n") }
    end

    private

    def render(entry)
      validate_fields(entry)
      name = line(entry, 'skill')
      identity = skill_identity(entry)
      lines = ["**Source:** #{line(identity, 'source')}", "**Revision:** #{line(identity, 'revision')}",
               command_line(entry), *findings(entry), *CompanionOutcome.new(entry).lines,
               commit_line(entry), artifact_line(entry['artifacts'])]
      "**#{name}**\n\n#{lines.compact.map { |item| "- #{item}" }.join("\n")}"
    end

    def findings(entry)
      ["**What it checked:** #{line(entry, 'checked')}", "**Result:** #{line(entry, 'result')}",
       "**Not covered:** #{line(entry, 'not_covered')}"]
    end

    def validate_fields(entry)
      return if entry.is_a?(Hash) && (REQUIRED - entry.keys).empty? &&
                (entry.keys - REQUIRED - DISCRIMINATORS - CompanionOutcome::FIELDS).empty?

      raise Error, 'Publication companion_results run fields do not match the allowlist.'
    end

    # A run names its skill as supplied. It shows the kept revision only when every record it names shows the same.
    def skill_identity(entry)
      criteria = entry.slice(*DISCRIMINATORS).each_key { |field| line(entry, field) }
      identities, shown = matching_identities(entry['skill'], criteria).transpose.map(&:uniq)
      raise Error, 'Publication companion_results skill matches no skills_used record.' unless identities
      raise Error, 'Publication companion_results skill is ambiguous; supply source or revision.' unless identities.one?

      (shown.one? ? shown : identities).first
    end

    def matching_identities(name, criteria)
      @skills.select { |skill, _| skill.is_a?(Hash) && skill['name'] == name && skill >= criteria }
             .map { |pair| pair.map { |skill| skill.slice(*DISCRIMINATORS) } }
    end

    def line(entry, field)
      value = entry[field]
      refuse_path(value, field)
      PublicationText.summary_text(value, "companion_results #{field}")
    end

    # A check done by reading or inspection has no command to rerun, so it renders as prose.
    def command_line(entry)
      return "**Manual check:** #{line(entry, 'command')}" if CompanionOutcome.new(entry).manual?

      "**Command:** `#{command(entry['command'])}`"
    end

    def command(value)
      unless value.is_a?(String) && !value.strip.empty? && !value.match?(%r{[`\r\n]|</})
        raise Error, 'Publication companion_results command must be one nonempty line without backticks or </.'
      end

      refuse_path(value, 'command')
      value
    end

    def commit_line(entry)
      sha = line(entry, 'commit')
      raise Error, 'Publication companion_results commit must be a full SHA.' unless SHA.match?(sha)

      label = if !SHA.match?(@head.to_s)
                ' · head unknown'
              elsif !sha.casecmp?(@head)
                ' · stale'
              end
      "**Commit:** `#{sha}`#{label}"
    end

    def artifact_line(value)
      raise Error, 'Publication companion_results artifacts must be a list.' unless value.is_a?(Array)
      return if value.empty?

      "**Artifacts:** #{value.map { |link| artifact_link(link) }.join(' · ')}"
    end

    def artifact_link(value)
      uri = URI.parse(value) if value.is_a?(String) && !value.match?(/[[:space:]<>]/)
      unless uri.is_a?(URI::HTTP) && !uri.host.to_s.empty?
        raise Error, 'Publication companion_results artifacts must be HTTP or HTTPS URLs.'
      end

      refuse_path(URI::DEFAULT_PARSER.unescape("?#{uri.query}##{uri.fragment}").scrub, 'artifacts')
      "<#{value}>"
    rescue URI::InvalidURIError
      raise Error, 'Publication companion_results artifacts must be HTTP or HTTPS URLs.'
    end

    def refuse_path(value, field)
      return unless value.is_a?(String) && LOCAL_PATH.match?(value)

      raise Error, "Publication companion_results #{field} contains a local absolute path."
    end
  end
end
