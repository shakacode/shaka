# frozen_string_literal: true

require 'cgi'
require_relative '../error'
require_relative '../publication/rendered_prose'
require_relative '../publication/text'

module Shaka
  module UiCheck
    # Formats lead images above automatically collapsed original captures in a UI check comment.
    module CaptureSections
      DETAILS_BLOCK = %r{<details\b[^>]*>(?:(?!</?details\b).)*</details>}im
      DISCLOSURE = %r{<details\b[^>]*>\s*<summary>(.*?)</summary>(.*?)</details>}m

      module_function

      # Places unreferenced lead images above collapsed originals so gh does not append them below.
      def render(note:, content:, captures:, originals:)
        return note if originals.empty?

        check_unplaced_originals(originals, note)
        parts = [note, *unplaced_images(captures, note), originals_section(originals, content['originals_summary'])]
        parts.join("\n\n")
      end

      # Confirms GitHub rendered the generated disclosure at top level outside code blocks.
      def verify_rendering!(html, content:, captures:, originals:, note:)
        return if originals.empty?

        bare = RenderedProse.bare(html)
        expected = CGI.unescapeHTML(summary_label(content['originals_summary'])).strip
        return if disclosure_rendered?(bare, expected, captures:, originals:, note:)

        raise Error, 'GitHub did not render the originals disclosure and images; check for unclosed code fences ' \
                     'or HTML tags in body.'
      end

      def disclosure_rendered?(bare, expected, captures:, originals:, note:)
        match = top_level_disclosure(bare, expected)
        return false unless match && match[2].scan(/<img\b/).size >= originals.length

        strip_details(bare).scan(/<img\b/).size >= unplaced_images(captures, note).length
      end

      def top_level_disclosure(bare, expected)
        matches = []
        bare.scan(DISCLOSURE) do
          match = Regexp.last_match
          plain = CGI.unescapeHTML(match[1].gsub(/<[^>]+>/, '')).strip
          matches << match if plain == expected && top_level?(bare, match.begin(0))
        end
        matches.last
      end

      def top_level?(bare, offset)
        prefix = bare[0, offset]
        prefix.scan(/<details\b/i).size == prefix.scan(%r{</details>}i).size
      end

      def strip_details(html)
        out = html
        loop do
          stripped = out.gsub(DETAILS_BLOCK, '')
          return out if stripped == out

          out = stripped
        end
      end

      def check_unplaced_originals(originals, note)
        placed = originals.map { |entry| Captures.split(entry).first }.select { |path| note.include?("](#{path})") }
        return if placed.empty?

        raise Error, 'UI check originals must not also be placed in body; remove the body reference so ui-check ' \
                     "can collapse them: #{placed.join(', ')}"
      end

      def unplaced_images(captures, note)
        captures.filter_map do |entry|
          path, = Captures.split(entry)
          Captures.markdown(entry) if Captures.image?(entry) && !note.include?("](#{path})")
        end
      end

      def summary_label(summary)
        summary.nil? ? 'Original captures' : PublicationText.summary_text(summary, 'originals_summary')
      end

      def originals_section(originals, summary)
        images = originals.map { |entry| Captures.markdown(entry) }.join("\n\n")
        "<details>\n<summary>#{summary_label(summary)}</summary>\n\n#{images}\n\n</details>"
      end
    end
  end
end
