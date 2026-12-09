# frozen_string_literal: true

require 'securerandom'
require_relative '../error'
require_relative '../publication/rendered_prose'
require_relative '../publication/text'
require_relative 'history'

module Shaka
  module UiCheck
    # Formats lead images above automatically collapsed original captures in a UI check comment.
    module CaptureSections
      DETAILS_BLOCK = %r{<details\b[^>]*>(?:(?!</?details\b).)*</details>}im
      DISCLOSURE = %r{<details\b[^>]*>\s*<summary>.*?</summary>(.*?)</details>}im
      SUMMARY = 'Original captures'

      module_function

      def validated_note(content)
        note = PublicationText.required(content['body'], 'body').strip
        return note unless History.reserved?(note)

        raise Error, 'UI check body must not contain Shaka history markers; earlier evidence is carried for you.'
      end

      # In originals mode, ui-check owns attachment layout: lead images sit above collapsed originals.
      # Optional `targets` substitutes space-free sentinel destinations for GitHub Markdown preview.
      def render(note:, captures:, originals:, targets: nil)
        return note if originals.empty?

        check_unplaced_attachments(captures + originals, note)
        leads = format_entries(lead_images(captures), targets&.fetch(:leads))
        origs = format_entries(originals, targets&.fetch(:originals))
        [note, *leads, originals_section(origs)].join("\n\n")
      end

      def preview_targets(captures:, originals:, token: SecureRandom.hex(8))
        {
          leads: lead_images(captures).each_index.map { |idx| "shaka-preview-#{token}-lead-#{idx}.png" },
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
                     'or HTML tags in body (or Markdown renderer changes).'
      end

      # Confirms uploaded lead and original URLs stayed in their intended sections before folding earlier checks.
      def confirm_layout!(published_body, captures:, originals:)
        return if originals.empty?
        return if layout_confirmed?(published_body, captures:, originals:)

        raise Error, 'Uploaded UI check misplaced lead or original captures outside the originals disclosure; ' \
                     'inspect and edit the comment.'
      end

      def layout_confirmed?(published_body, captures:, originals:)
        current = published_body.split('<!-- shaka:ui-history -->', 2).first.to_s
        before_details, rest = current.split("<details>\n<summary>#{SUMMARY}</summary>", 2)
        return false unless rest

        inside_details, = rest.split('</details>', 2)
        Captures.urls(before_details).length >= lead_images(captures).length &&
          Captures.urls(inside_details).length >= originals.length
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

      def check_unplaced_attachments(attachments, note)
        placed = attachments.map { |entry| Captures.split(entry).first }.select { |path| note.include?("](#{path})") }
        return if placed.empty?

        raise Error, 'When originals are supplied, leave captures and originals out of body so ui-check can place ' \
                     "lead images above collapsed originals: #{placed.join(', ')}"
      end

      def lead_images(captures) = captures.select { |entry| Captures.image?(entry) }

      def originals_section(images)
        "<details>\n<summary>#{SUMMARY}</summary>\n\n#{images.join("\n\n")}\n\n</details>"
      end
    end
  end
end
