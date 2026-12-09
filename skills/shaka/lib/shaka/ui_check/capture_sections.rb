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
      # Optional `targets` substitutes space-free sentinel destinations for GitHub Markdown preview.
      def render(note:, content:, captures:, originals:, targets: nil)
        return note if originals.empty?

        check_unplaced_originals(originals, note)
        leads = format_entries(unplaced_entries(captures, note), targets&.fetch(:leads))
        origs = format_entries(originals, targets&.fetch(:originals))
        [note, *leads, originals_section(origs, content['originals_summary'])].join("\n\n")
      end

      def preview_targets(captures:, originals:, note:, token: SecureRandom.hex(8))
        {
          leads: unplaced_entries(captures, note).each_index.map { |idx| "shaka-preview-#{token}-lead-#{idx}.png" },
          originals: originals.each_index.map { |idx| "shaka-preview-#{token}-orig-#{idx}.png" }
        }
      end

      def verify_rendering!(html, targets)
        bare = RenderedProse.bare(html)
        outside = strip_details(bare)
        leads_ok = targets[:leads].all? { |url| rendered_img?(outside, url) }
        origs_ok = preview_disclosure?(bare, targets[:originals])
        return if leads_ok && origs_ok

        raise Error, 'GitHub did not render the originals disclosure and images; check for unclosed code fences ' \
                     'or HTML tags in body.'
      end

      def format_entries(entries, targets)
        entries.each_with_index.map do |entry, idx|
          target = targets&.fetch(idx)
          next Captures.markdown(entry) unless target

          _path, alt = Captures.split(entry)
          "![#{Captures.escaped(alt)}](#{target})"
        end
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

      def summary_label(summary)
        summary.nil? ? 'Original captures' : PublicationText.summary_text(summary, 'originals_summary')
      end

      def originals_section(images, summary)
        "<details>\n<summary>#{summary_label(summary)}</summary>\n\n#{images.join("\n\n")}\n\n</details>"
      end
    end
  end
end
