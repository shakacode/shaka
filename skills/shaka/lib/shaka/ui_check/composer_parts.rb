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

      def margin(value)
        rounded = value.round(2)
        rounded.zero? ? '0' : "-#{px(rounded)}px"
      end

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

    # Extracts natural pixel dimensions and validates basic container framing for PNG, JPEG, and WebP.
    module ComposerImage
      READERS = { 'image/png' => :png_size, 'image/jpeg' => :jpeg_size, 'image/webp' => :webp_size }.freeze
      JPEG_SOF = [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF].freeze
      JPEG_STANDALONE = [0x01, *(0xD0..0xD8)].freeze

      module_function

      def dimensions(bytes, mime)
        reader = READERS[mime]
        size = reader && public_send(reader, bytes)
        size if size&.length == 2 && size.all?(&:positive?)
      end

      def png_size(bytes)
        return nil unless bytes.bytesize >= 33 && bytes.start_with?("\x89PNG\r\n\x1A\n".b)
        return nil unless bytes.byteslice(12, 4) == 'IHDR'.b && valid_png_chunks?(bytes)

        bytes.byteslice(16, 8).unpack('NN')
      end

      def valid_png_chunks?(bytes)
        pos = 8
        saw_idat = false
        while pos + 12 <= bytes.bytesize
          len, type = bytes.byteslice(pos, 8).unpack('Na4')
          return false if (pos += 12 + len) > bytes.bytesize
          return saw_idat if type == 'IEND'.b

          saw_idat ||= type == 'IDAT'.b
        end
        false
      end

      def webp_size(bytes)
        return nil unless valid_webp_container?(bytes)

        case bytes.byteslice(12, 4)
        when 'VP8 '.b then vp8_size(bytes)
        when 'VP8L'.b then vp8l_size(bytes)
        when 'VP8X'.b then vp8x_size(bytes)
        end
      end

      def valid_webp_container?(bytes)
        return false unless bytes.bytesize >= 25 && bytes.start_with?('RIFF'.b) && bytes.byteslice(8, 4) == 'WEBP'.b

        riff_size = bytes.byteslice(4, 4).unpack1('V')
        chunk_size = bytes.byteslice(16, 4).unpack1('V')
        riff_size >= 16 && riff_size + 8 <= bytes.bytesize && 20 + chunk_size <= bytes.bytesize
      end

      def vp8_size(bytes)
        return nil unless bytes.bytesize >= 30 && bytes.byteslice(23, 3) == "\x9D\x01\x2A".b

        bytes.byteslice(26, 4).unpack('vv').map { |dim| dim & 0x3FFF }
      end

      def vp8l_size(bytes)
        return nil unless bytes.getbyte(20) == 0x2F

        bits = bytes.byteslice(21, 4).unpack1('V')
        [(bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1]
      end

      def vp8x_size(bytes)
        return nil unless bytes.bytesize >= 30

        [24, 27].map { |off| (bytes.byteslice(off, 3) + "\x00".b).unpack1('V') + 1 }
      end

      def jpeg_size(bytes)
        return nil unless bytes.bytesize >= 4 && bytes.start_with?("\xFF\xD8".b)

        scan_jpeg(bytes, 2)
      end

      def scan_jpeg(bytes, pos)
        size = nil
        while pos < bytes.bytesize
          marker, pos = next_jpeg_marker(bytes, pos)
          return jpeg_terminal(bytes, marker, pos, size) if marker.nil? || [0xD9, 0xDA].include?(marker)
          next if JPEG_STANDALONE.include?(marker)

          found, pos = jpeg_segment(bytes, marker, pos)
          return nil if pos.nil?

          size ||= found
        end
      end

      def jpeg_terminal(bytes, marker, pos, size)
        size if marker == 0xDA && size && bytes.byteslice(pos..)&.include?("\xFF\xD9".b)
      end

      def next_jpeg_marker(bytes, pos)
        return [nil, pos] unless bytes.getbyte(pos) == 0xFF

        pos += 1 while bytes.getbyte(pos) == 0xFF
        [bytes.getbyte(pos), pos + 1]
      end

      def jpeg_segment(bytes, marker, pos)
        len = bytes.byteslice(pos, 2)&.unpack1('n')
        return [nil, nil] if !len || len < 2 || pos + len > bytes.bytesize
        return jpeg_sof(bytes, pos, len) if JPEG_SOF.include?(marker)

        [nil, pos + len]
      end

      def jpeg_sof(bytes, pos, len)
        return [nil, nil] if len < 7

        [bytes.byteslice(pos + 3, 4).unpack('nn').reverse, pos + len]
      end
    end

    # One side (before or after) with an embedded data URI and CSS crop geometry.
    ComposerSide = Data.define(:role, :path, :data_uri, :label, :caption, :alt, :image_width, :crop_x, :crop_y) do
      def self.parse(raw, role:, shot_width:, base_dir:)
        raise Error, "Comparison #{role} must be a JSON object." unless raw.is_a?(Hash)

        caption = PublicationText.single_line(raw['caption'], "#{role}.caption")
        alt = raw['alt'].nil? ? caption : PublicationText.single_line(raw['alt'], "#{role}.alt")
        path, data_uri, size = read_image(raw['image'], role:, base_dir:)
        new(role:, path:, data_uri:, caption:, alt:,
            label: PublicationText.single_line(raw['label'], "#{role}.label"),
            **crop_args(raw, role, shot_width, size))
      end

      def self.crop_args(raw, role, shot_width, size)
        width = raw['image_width']
        img_w = width.nil? ? shot_width : ComposerFormat.number(width, "#{role}.image_width", min: 0, strict_min: true)
        crop_x = ComposerFormat.number(raw.fetch('crop_x', 0), "#{role}.crop_x", min: 0)
        crop_y = ComposerFormat.number(raw.fetch('crop_y', 0), "#{role}.crop_y", min: 0)
        check_visible_crop(role:, img_w:, crop_x:, crop_y:, size:)
        { image_width: img_w, crop_x:, crop_y: }
      end

      def self.check_visible_crop(role:, img_w:, crop_x:, crop_y:, size:)
        img_w_px = img_w.round(2)
        raise Error, "Comparison #{role}.image_width must round to > 0px." unless img_w_px.positive?
        unless crop_x.round(2) < img_w_px
          raise Error, "Comparison #{role}.crop_x must be < #{role}.image_width (#{ComposerFormat.px(img_w)})."
        end

        check_visible_height(role:, img_w_px:, crop_y:, size:)
      end

      def self.check_visible_height(role:, img_w_px:, crop_y:, size:)
        displayed_h = img_w_px * size.last.to_f / size.first
        return if displayed_h.round(2).positive? && crop_y.round(2) < [displayed_h, displayed_h.round(2)].min

        raise Error, "Comparison #{role}.crop_y must be < displayed height (#{ComposerFormat.px(displayed_h)})."
      end

      def self.read_image(value, role:, base_dir:)
        raw = PublicationText.single_line(value, "#{role}.image")
        path = File.absolute_path?(raw) ? raw : File.join(base_dir, raw)
        mime = ComposerFormat::MIMES[File.extname(path).downcase]
        raise Error, "Comparison #{role}.image must be a readable PNG, JPEG, or WebP file: #{path}" unless
          mime && File.file?(path) && File.readable?(path)

        decode_image(path, mime, role)
      end

      def self.decode_image(path, mime, role)
        bytes = File.binread(path)
        size = ComposerImage.dimensions(bytes, mime)
        return [File.realpath(path), "data:#{mime};base64,#{[bytes].pack('m0')}", size] if size

        raise Error, "Comparison #{role}.image has an unreadable or truncated PNG, JPEG, or WebP container: #{path}"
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
