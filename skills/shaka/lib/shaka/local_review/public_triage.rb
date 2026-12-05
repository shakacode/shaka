# frozen_string_literal: true

require_relative 'assessment'

module Shaka
  # Unknown older metadata stays in the private ledger, never promoted to a public comment.
  module LocalReviewPublicTriage
    FIELDS = %w[id summary class disposition commit note reported_as decision by recorded_at].freeze
    CHANGEABLE = FIELDS - %w[id recorded_at]
    # Characters each history section may use in the main comment, which also holds the findings and
    # the newest reports under GitHub's 65,536-character limit. Older lines past it stay in the ledger.
    SECTION_BUDGET = 12_000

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
    # Line breaks from older records become spaces. Text a span cannot hold exactly, with a run of
    # backticks, or a space or backtick at either end, takes the encoded form instead, which is longer but exact.
    def code(value)
      text = text(value).gsub(/\s*[\r\n]\s*/, ' ')
      return literal(text) if text.empty? || text.match?(/``|\A[\s`]|[\s`]\z/)

      fence = text.include?('`') ? '``' : '`'
      "#{fence}#{text}#{fence}"
    end

    # Each entry lists its full line, then a shorter one. Newest first, each entry takes the longest
    # line that still fits the section budget, so a long entry shrinks instead of hiding newer ones.
    def within_budget(entries, noun)
      kept = fitted(entries)
      omitted = entries.size - kept.size
      return kept if omitted.zero?

      ["- #{omitted} earlier #{noun} stay in the private ledger; this comment has no room for them.", *kept]
    end

    def fitted(entries)
      used = 0
      entries.reverse.filter_map do |choices|
        line = choices.find { |choice| used + choice.size + 1 <= SECTION_BUDGET }
        used += line.size + 1 if line
        line
      end.reverse
    end

    # Encode punctuation before GFM can treat it as links, images, or emphasis inside inline HTML.
    def literal(value)
      text = value.to_s.gsub(/[^\p{Alnum} ]/) { |character| "&##{character.ord};" }
      "<code>#{text}</code>"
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
