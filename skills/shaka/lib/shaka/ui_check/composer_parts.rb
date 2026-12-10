# frozen_string_literal: true

require 'cgi/escape'
require_relative '../error'
require_relative '../publication/text'

module Shaka
  module UiCheck
    # Numeric, range, and HTML escaping helpers for before/after comparison composition.
    module ComposerFormat
      MIMES = { '.png' => 'image/png', '.jpg' => 'image/jpeg', '.jpeg' => 'image/jpeg', '.webp' => 'image/webp' }.freeze
      MAX_CALLOUTS = 12

      module_function

      def escape(text) = CGI.escapeHTML(text.to_s)

      def px(value)
        rounded = value.round(2)
        rounded == rounded.to_i ? rounded.to_i.to_s : format('%g', rounded)
      end

      def margin(value) = value.zero? ? '0' : "-#{px(value)}px"

      def number(value, field, min: nil, max: nil, strict_min: false)
        raise Error, "Comparison #{field} must be a finite number." unless value.is_a?(Numeric) && value.finite?

        check_min(value, field, min, strict_min)
        raise Error, "Comparison #{field} must be <= #{max}." if max && value > max

        value
      end

      def check_min(value, field, min, strict)
        return unless min

        op = strict ? :> : :>=
        raise Error, "Comparison #{field} must be #{op} #{min}." unless value.public_send(op, min)
      end

      def integer(value, field, range:, default:)
        return default if value.nil?
        raise Error, "Comparison #{field} must be an integer between #{range.begin} and #{range.end}." unless
          value.is_a?(Integer) && range.cover?(value)

        value
      end
    end

    # One side (before or after) with an embedded data URI and CSS crop geometry.
    ComposerSide = Data.define(:role, :path, :data_uri, :label, :caption, :alt, :image_width, :crop_x, :crop_y) do
      def self.parse(raw, role:, shot_width:, base_dir:)
        raise Error, "Comparison #{role} must be a JSON object." unless raw.is_a?(Hash)

        caption = PublicationText.single_line(raw['caption'], "#{role}.caption")
        alt = raw['alt'].nil? ? caption : PublicationText.single_line(raw['alt'], "#{role}.alt")
        path, data_uri = read_image(raw['image'], role:, base_dir:)
        new(role:, path:, data_uri:, caption:, alt:,
            label: PublicationText.single_line(raw['label'], "#{role}.label"), **crop_args(raw, role, shot_width))
      end

      def self.crop_args(raw, role, shot_width)
        width = raw['image_width']
        img_w = width.nil? ? shot_width : ComposerFormat.number(width, "#{role}.image_width", min: 0, strict_min: true)
        crop_x = ComposerFormat.number(raw.fetch('crop_x', 0), "#{role}.crop_x", min: 0)
        raise Error, "Comparison #{role}.crop_x must be < #{role}.image_width (#{img_w})." unless crop_x < img_w

        { image_width: img_w, crop_x:, crop_y: ComposerFormat.number(raw.fetch('crop_y', 0), "#{role}.crop_y", min: 0) }
      end

      def self.read_image(value, role:, base_dir:)
        raw = PublicationText.single_line(value, "#{role}.image")
        path = File.absolute_path?(raw) ? raw : File.join(base_dir, raw)
        mime = ComposerFormat::MIMES[File.extname(path).downcase]
        raise Error, "Comparison #{role}.image must be a readable PNG, JPEG, or WebP file: #{path}" unless
          mime && File.file?(path) && File.readable?(path)

        [File.realpath(path), "data:#{mime};base64,#{[File.binread(path)].pack('m0')}"]
      end

      def render_div
        prefix = role == 'before' ? 'Before' : 'After'
        style = "width: #{ComposerFormat.px(image_width)}px; " \
                "margin: #{ComposerFormat.margin(crop_y)} 0 0 #{ComposerFormat.margin(crop_x)}"
        %(<div class="shot #{role}"><img src="#{data_uri}" alt="#{prefix}: #{ComposerFormat.escape(alt)}" ) +
          %(style="#{style}"></div>)
      end
    end

    # One pane-local highlight rectangle inside the before or after shot.
    ComposerBox = Data.define(:x, :y, :width, :height) do
      def self.parse(raw, field:, shot_width:, shot_height:)
        return nil if raw.nil?
        raise Error, "Comparison #{field} must be a JSON object." unless raw.is_a?(Hash)

        box = new(x: ComposerFormat.number(raw['x'], "#{field}.x", min: 0, max: shot_width),
                  y: ComposerFormat.number(raw['y'], "#{field}.y", min: 0, max: shot_height),
                  width: ComposerFormat.number(raw['width'], "#{field}.width", min: 0, strict_min: true),
                  height: ComposerFormat.number(raw['height'], "#{field}.height", min: 0, strict_min: true))
        check_bounds(box, field:, shot_width:, shot_height:)
      end

      def self.check_bounds(box, field:, shot_width:, shot_height:)
        raise Error, "Comparison #{field} extends past shot_width (#{shot_width})." if box.x + box.width > shot_width
        if box.y + box.height > shot_height
          raise Error, "Comparison #{field} extends past shot_height (#{shot_height})."
        end

        box
      end

      def mid_y = y + (height / 2.0)
    end
  end
end
