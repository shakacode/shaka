# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/comment_attachments'
require_relative '../publication/text'
require_relative 'capture_sections'

module Shaka
  module UiCheck
    # The captures a UI check shows, read from its Markdown: uploads, or files a check committed to the
    # repository because its token could not upload (see CommentAttachments).
    module Captures
      URL = %r{https://github\.com/(?:(?:user-attachments/assets|[\w.-]+/[\w.-]+/assets/\d+)/[\w-]+|
                [\w.-]+/[\w.-]+/blob/\h{40}/ui-check/[\w.-]+\?raw=true(?![\w%&=/-]))}x

      module_function

      def urls(body) = body.to_s.scan(URL).uniq

      # Each "PATH#ALT TEXT" names a local file for gh to upload.
      def paths(captures)
        captures.map do |capture|
          path, = split(capture)
          readable = File.file?(path) && File.readable?(path)
          raise Error, "UI check capture is not a readable file: #{path}" unless readable

          path
        end
      end

      def split(capture)
        raise Error, 'Each UI check capture must be a "PATH#ALT TEXT" string.' unless capture.is_a?(String)

        path, alt = capture.split('#', 2)
        [path, alt.to_s.empty? ? File.basename(path) : alt]
      end

      def image?(capture) = split(capture).first.match?(CommentAttachments::IMAGE)

      def markdown(capture)
        path, alt = split(capture)
        "![#{escaped(alt)}](#{path})"
      end

      def escaped(label)
        label.gsub(/[\[\]\\]/) { |char| "\\#{char}" }.gsub('<', '&lt;').gsub(/\s*[\r\n]+\s*/, ' ')
      end

      # Validates captures and originals, returning [captures, originals, attachments].
      def prepare(content)
        captures = PublicationText.list(content['captures'], 'captures')
        originals = PublicationText.list(content['originals'], 'originals')
        attachments = captures + originals
        paths(attachments)
        check_originals(originals, captures:)
        [captures, originals, attachments]
      end

      # Originals belong in the collapsed disclosure; recordings stay in captures and paths stay unique.
      def check_originals(originals, captures:)
        return if originals.empty?
        unless captures.any? { |entry| image?(entry) }
          raise Error, 'UI check originals require at least one lead image in captures.'
        end

        overlap = unique_paths(originals, 'originals', images_only: true) & unique_paths(captures, 'captures')
        raise Error, "UI check lists the same file in captures and originals: #{overlap.join(', ')}" if overlap.any?
      end

      def unique_paths(entries, field, images_only: false)
        paths = entries.map { |entry| images_only ? check_original_image(entry) : File.expand_path(split(entry).first) }
        raise Error, "UI check #{field} must not list the same file twice." if paths.uniq!

        paths
      end

      def check_original_image(entry)
        path, = split(entry)
        return File.expand_path(path) if path.match?(CommentAttachments::IMAGE)

        raise Error, "UI check originals must be image files; leave recordings in captures: #{path}"
      end

      def render_sections(**) = CaptureSections.render(**)
    end
  end
end
