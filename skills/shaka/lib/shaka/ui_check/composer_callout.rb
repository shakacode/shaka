# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/text'
require_relative 'composer_parts'

module Shaka
  module UiCheck
    # One numbered callout in the center gap pointing to before and/or after highlights.
    ComposerCallout = Data.define(:index, :title, :detail, :y, :label_position, :before, :after) do
      def self.parse_all(raw, shot_width:, shot_height:)
        raise Error, 'Comparison callouts must be a non-empty list.' unless raw.is_a?(Array) && !raw.empty?
        if raw.length > ComposerFormat::MAX_CALLOUTS
          raise Error, "Comparison supports at most #{ComposerFormat::MAX_CALLOUTS} callouts."
        end

        raw.each_with_index.map { |item, i| parse(item, index: i + 1, shot_width:, shot_height:) }
      end

      def self.parse(raw, index:, shot_width:, shot_height:)
        raise Error, "Comparison callouts[#{index - 1}] must be a JSON object." unless raw.is_a?(Hash)

        before, after = parse_boxes(raw, index:, shot_width:, shot_height:)
        new(index:, title: PublicationText.single_line(raw['title'], "callouts[#{index - 1}].title"),
            detail: optional_detail(raw['detail'], index), y: badge_y(raw['y'], before, after, shot_height, index),
            label_position: parse_position(raw['label_position'], index), before:, after:)
      end

      def self.parse_boxes(raw, index:, shot_width:, shot_height:)
        before = ComposerBox.parse(raw['before'], field: "callouts[#{index - 1}].before", shot_width:, shot_height:)
        after = ComposerBox.parse(raw['after'], field: "callouts[#{index - 1}].after", shot_width:, shot_height:)
        raise Error, "Comparison callouts[#{index - 1}] must set before, after, or both." unless before || after

        [before, after]
      end

      def self.optional_detail(value, index)
        return nil if value.nil? || (value.is_a?(String) && value.strip.empty?)

        PublicationText.single_line(value, "callouts[#{index - 1}].detail")
      end

      def self.badge_y(value, before, after, shot_height, index)
        return ComposerFormat.number(value, "callouts[#{index - 1}].y", min: 14, max: shot_height - 14) unless
          value.nil?

        mids = [before&.mid_y, after&.mid_y].compact
        (mids.sum / mids.length).clamp(14.0, (shot_height - 14).to_f)
      end

      def self.parse_position(value, index)
        pos = value.nil? ? 'below' : value
        return pos if %w[below above].include?(pos)

        raise Error, "Comparison callouts[#{index - 1}].label_position must be below or above."
      end

      def render_svg(shot_width, gap)
        center_x = shot_width + (gap / 2)
        ['      <g>', badge_svg(center_x), *label_svg(center_x), *before_svg(center_x),
         *after_svg(center_x, shot_width + gap), '      </g>'].join("\n")
      end

      private

      def badge_svg(center_x)
        center_y = ComposerFormat.px(y)
        %(        <circle class="badge" cx="#{center_x}" cy="#{center_y}" r="14"/>) +
          %(<text class="num" x="#{center_x}" y="#{center_y}">#{index}</text>)
      end

      def label_svg(center_x)
        title_y, detail_y = label_ys
        escaped = ComposerFormat.escape(title)
        out = [%(        <text x="#{center_x}" y="#{ComposerFormat.px(title_y)}">#{escaped}</text>)]
        if detail
          line = %(        <text class="sub" x="#{center_x}" ) +
                 %(y="#{ComposerFormat.px(detail_y)}">#{ComposerFormat.escape(detail)}</text>)
          out << line
        end
        out
      end

      def label_ys
        return [y + 38, y + 60] if label_position == 'below'

        detail ? [y - 42, y - 20] : [y - 24, y - 24]
      end

      def before_svg(center_x)
        return [] unless before

        [arrow_svg(center_x - 16, before.x + before.width + 4, before.mid_y), rect_svg(before.x, before)]
      end

      def after_svg(center_x, after_left)
        return [] unless after

        [arrow_svg(center_x + 16, after_left + after.x - 4, after.mid_y), rect_svg(after_left + after.x, after)]
      end

      def arrow_svg(start_x, end_x, end_y)
        %(        <line x1="#{start_x}" y1="#{ComposerFormat.px(y)}" x2="#{ComposerFormat.px(end_x)}" ) +
          %(y2="#{ComposerFormat.px(end_y)}" marker-end="url(#arrow)"/>)
      end

      def rect_svg(left_x, box)
        %(        <rect class="mark" x="#{ComposerFormat.px(left_x)}" y="#{ComposerFormat.px(box.y)}" ) +
          %(width="#{ComposerFormat.px(box.width)}" height="#{ComposerFormat.px(box.height)}" rx="6"/>)
      end
    end
  end
end
