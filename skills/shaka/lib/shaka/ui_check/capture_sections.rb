# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/comment_attachments'
require_relative '../publication/text'
require_relative 'history'

module Shaka
  module UiCheck
    # Validates comparison layout and formats lead images, comparison notes, and collapsed originals.
    module CaptureSections
      STATIC_IMAGE = /\.(?:png|jpe?g|webp)\z/i
      BEFORE_TOKEN = /(?<![a-z0-9])before(?![a-z0-9])/i
      AFTER_TOKEN = /(?<![a-z0-9])after(?![a-z0-9])/i
      DETAILS_BLOCK = %r{<details\b[^>]*>(?:(?!</?details\b).)*</details>}im

      module_function

      def check_comparison(captures, body:, unpaired_reason:)
        return if unpaired_reason

        visible = strip_details(body)
        top_images = captures.select { |entry| top_level_static_image?(entry, body:, visible:) }
        return unless separate_before_after?(top_images, visible:)

        raise Error, 'UI check puts separate before and after images in captures. Compose a side-by-side ' \
                     'comparison with shaka ui-check compose (or before-after-template.html), put the comparison ' \
                     'image in captures, and move raw captures to originals; or supply unpaired_reason.'
      end

      def strip_details(text)
        out = text.to_s
        loop do
          stripped = out.gsub(DETAILS_BLOCK, '')
          return out if stripped == out

          out = stripped
        end
      end

      def top_level_static_image?(entry, body:, visible:)
        path, = Captures.split(entry)
        return false unless path.match?(STATIC_IMAGE)

        ref = "](#{path})"
        !body.include?(ref) || visible.include?(ref)
      end

      def separate_before_after?(entries, visible:)
        labels = entries.map { |entry| role_label(entry, visible) }
        has_before = labels.any? { |label| label.match?(BEFORE_TOKEN) && !label.match?(AFTER_TOKEN) }
        has_after = labels.any? { |label| label.match?(AFTER_TOKEN) && !label.match?(BEFORE_TOKEN) }
        has_before && has_after
      end

      def role_label(entry, visible)
        path, alt = Captures.split(entry)
        body_alts = visible.scan(/!\[((?:\\.|[^\]\\])*)\]\(#{Regexp.escape(path)}\)/).flatten
                           .map { |text| text.gsub(/\\(.)/, '\1') }
        [File.basename(path, '.*'), alt, *body_alts].join(' ')
      end

      # Places unreferenced lead images above collapsed originals so gh does not append them below.
      def render(note:, content:, captures:, originals:)
        unpaired = parse_unpaired_reason(content['unpaired_reason'])
        check_unplaced_originals(originals, note)
        check_comparison(captures, body: note, unpaired_reason: unpaired)
        assemble(note, unpaired, captures, originals, content['originals_summary'])
      end

      def parse_unpaired_reason(raw)
        return nil if raw.nil?

        reason = PublicationText.single_line(raw, 'unpaired_reason')
        raise Error, 'UI check unpaired_reason must not contain Shaka history markers.' if History.reserved?(reason)

        reason
      end

      def check_unplaced_originals(originals, note)
        placed = originals.map { |entry| Captures.split(entry).first }.select { |path| note.include?("](#{path})") }
        return if placed.empty?

        raise Error, 'UI check originals must not also be placed in body; remove the body reference so ui-check ' \
                     "can collapse them: #{placed.join(', ')}"
      end

      def assemble(note, unpaired, captures, originals, summary)
        parts = [note]
        parts << "Comparison note: #{unpaired}" if unpaired
        if originals.any?
          parts.concat(unplaced_images(captures, note))
          parts << originals_section(originals, summary)
        end
        parts.join("\n\n")
      end

      def unplaced_images(captures, note)
        captures.filter_map do |entry|
          path, = Captures.split(entry)
          Captures.markdown(entry) if Captures.image?(entry) && !note.include?("](#{path})")
        end
      end

      def originals_section(originals, summary)
        label = summary.nil? ? 'Original captures' : PublicationText.summary_text(summary, 'originals_summary')
        images = originals.map { |entry| Captures.markdown(entry) }.join("\n\n")
        "<details>\n<summary>#{label}</summary>\n\n#{images}\n\n</details>"
      end
    end
  end
end
