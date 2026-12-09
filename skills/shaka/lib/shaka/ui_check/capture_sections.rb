# frozen_string_literal: true

require 'securerandom'
require_relative '../error'
require_relative '../publication/rendered_prose'
require_relative '../publication/text'

module Shaka
  module UiCheck
    # Formats lead images above automatically collapsed original captures in a UI check comment.
    module CaptureSections
      DETAILS_BLOCK = %r{<details\b[^>]*>(?:(?!</?details\b).)*</details>}im
      DISCLOSURE = %r{<details\b[^>]*>\s*<summary>.*?</summary>(.*?)</details>}im

      module_function

      # Places unreferenced lead images above collapsed originals so gh does not append them below.
      def render(note:, content:, captures:, originals:)
        return note if originals.empty?

        check_unplaced_originals(originals, note)
        parts = [note, *unplaced_images(captures, note), originals_section(originals, content['originals_summary'])]
        parts.join("\n\n")
      end

      # Builds a preview copy using unique space-free image targets so GFM renders spaced local paths
      # and verifies the generated disclosure without relying on counts or summary-text matches.
      def preview(body, captures:, originals:, note:, token: SecureRandom.hex(8))
        leads = unplaced_entries(captures, note).each_with_index.map do |entry, idx|
          [entry, "shaka-preview-#{token}-lead-#{idx}.png"]
        end
        origs = originals.each_with_index.map do |entry, idx|
          [entry, "shaka-preview-#{token}-orig-#{idx}.png"]
        end
        rendered = (leads + origs).reduce(body) { |text, (entry, url)| swap_entry(text, entry, url) }
        { body: rendered, leads: leads.map(&:last), originals: origs.map(&:last) }
      end

      def verify_rendering!(html, preview)
        bare = RenderedProse.bare(html)
        outside = strip_details(bare)
        leads_ok = preview[:leads].all? { |url| rendered_img?(outside, url) }
        origs_ok = preview_disclosure?(bare, preview[:originals])
        return if leads_ok && origs_ok

        raise Error, 'GitHub did not render the originals disclosure and images; check for unclosed code fences ' \
                     'or HTML tags in body.'
      end

      def swap_entry(body, entry, url)
        _path, alt = Captures.split(entry)
        body.sub(Captures.markdown(entry)) { "![#{Captures.escaped(alt)}](#{url})" }
      end

      def rendered_img?(html, url) = html.match?(/<img\b[^>]*\bsrc="#{Regexp.escape(url)}"/i)

      def preview_disclosure?(bare, orig_urls)
        bare.scan(DISCLOSURE) do |inner,|
          match = Regexp.last_match
          next unless top_level?(bare, match.begin(0)) && !inner.match?(/<details\b/i)
          return true if orig_urls.all? { |url| rendered_img?(inner, url) }
        end
        false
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

      def unplaced_entries(captures, note)
        captures.select { |entry| Captures.image?(entry) && !note.include?("](#{Captures.split(entry).first})") }
      end

      def unplaced_images(captures, note) = unplaced_entries(captures, note).map { |entry| Captures.markdown(entry) }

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
