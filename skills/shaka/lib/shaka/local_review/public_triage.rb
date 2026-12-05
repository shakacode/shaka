# frozen_string_literal: true

require_relative 'assessment'

module Shaka
  # Unknown older metadata stays in the private ledger, never promoted to a public comment.
  module LocalReviewPublicTriage
    FIELDS = %w[id summary class disposition commit note reported_as decision by recorded_at].freeze
    CHANGEABLE = FIELDS - %w[id recorded_at]
    # A history value longer than this is shortened in the comment; the ledger keeps all of it, and
    # the comment stays within GitHub's size limit.
    HISTORY_LIMIT = 1_000

    module_function

    def snapshots(value) = value.map { |snapshot| snapshot.map { |finding| project(finding) } }

    # Pairs each earlier record with the next record of its finding (nil when the next triage omitted
    # it) and the fields that differ. A record that only gained a new time adds nothing for a reader,
    # unless it is the only sign that some of its fields stay private.
    def changes(earlier, current)
      states = snapshots(earlier) + snapshots([current])
      states.each_cons(2).flat_map { |before, after| before.filter_map { |old| change(old, after) } }
    end

    def change(old, after)
      # Validation reads IDs as text, so 1 and "1" name one finding.
      new = after.find { |finding| finding['id'].to_s == old['id'].to_s }
      return [old, nil, []] unless new

      fields = CHANGEABLE.reject { |key| old[key] == new[key] }
      [old, new, fields] unless fields.empty? && !old['unpublished_metadata']
    end

    # A Markdown code span shows its text as written: no links, emphasis or HTML, and no entity growth.
    # Its fence outruns any backticks inside, and line breaks from older records become spaces.
    def code(value, limit: nil)
      text = text(value).gsub(/\s*[\r\n]\s*/, ' ')
      text = shorten(text, limit) if limit
      text = ' ' if text.empty?
      fence = '`' * ((text.scan(/`+/).map(&:size).max || 0) + 1)
      pad = text.start_with?('`') || text.end_with?('`') ? ' ' : ''
      "#{fence}#{pad}#{text}#{pad}#{fence}"
    end

    def shorten(text, limit) = text.size > limit ? "#{text[0, limit]}… (#{text.size} characters)" : text

    # Reads one recorded value as plain text: an actor as its name and role, a list or object inline.
    def text(value)
      case value
      when nil then 'none'
      when Array then value.map { |item| text(item) }.join(', ')
      when Hash
        return "#{value['name']} (#{value['role']})" if value.keys.sort == %w[name role]

        value.map { |key, item| "#{key} #{text(item)}" }.join(', ')
      else value.to_s
      end
    end

    def project(value)
      kept = value.slice(*FIELDS)
      normalize_actor(kept)
      kept.delete('recorded_at') if kept.key?('recorded_at') && !recording_time?(kept['recorded_at'])
      kept['unpublished_metadata'] = true unless kept == value
      kept
    end

    def normalize_actor(kept)
      return unless kept.key?('by')

      by = actor(kept['by'])
      by ? kept['by'] = by : kept.delete('by')
    end

    def actor(value)
      return unless value.is_a?(Hash)

      LocalReviewAssessment.actor!(value.slice('name', 'role'))
    rescue Shaka::Error
      nil
    end

    def recording_time?(value)
      value.is_a?(String) && value.match?(LocalReviewAssessmentReferences::DATE)
    end
  end
end
