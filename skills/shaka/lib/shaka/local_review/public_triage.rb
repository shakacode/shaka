# frozen_string_literal: true

require_relative 'assessment'

module Shaka
  # Unknown older metadata stays in the private ledger, never promoted to a public comment.
  module LocalReviewPublicTriage
    FIELDS = %w[id summary class disposition commit note reported_as decision by recorded_at].freeze
    # The actor is compared but shown apart: the current one is published under triage attribution.
    CHANGEABLE = FIELDS - %w[id by recorded_at]

    module_function

    def snapshots(value) = value.map { |snapshot| snapshot.map { |finding| project(finding) } }

    # Pairs each earlier record with the next record of its finding (nil when the next triage omitted
    # it) and the fields that differ. A record that only gained a new time adds nothing for a reader.
    def changes(earlier, current)
      states = snapshots(earlier) + snapshots([current])
      states.each_cons(2).flat_map { |before, after| before.filter_map { |old| change(old, after) } }
    end

    def change(old, after)
      new = after.find { |finding| finding['id'] == old['id'] }
      return [old, nil, []] unless new

      fields = CHANGEABLE.reject { |key| old[key] == new[key] }
      [old, new, fields] unless fields.empty? && old['by'] == new['by']
    end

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
