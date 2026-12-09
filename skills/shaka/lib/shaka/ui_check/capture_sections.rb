# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/text'

module Shaka
  module UiCheck
    # Formats lead images above automatically collapsed original captures in a UI check comment.
    module CaptureSections
      module_function

      # Places unreferenced lead images above collapsed originals so gh does not append them below.
      def render(note:, content:, captures:, originals:)
        return note if originals.empty?

        check_unplaced_originals(originals, note)
        parts = [note, *unplaced_images(captures, note), originals_section(originals, content['originals_summary'])]
        parts.join("\n\n")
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

      def originals_section(originals, summary)
        label = summary.nil? ? 'Original captures' : PublicationText.summary_text(summary, 'originals_summary')
        images = originals.map { |entry| Captures.markdown(entry) }.join("\n\n")
        "<details>\n<summary>#{label}</summary>\n\n#{images}\n\n</details>"
      end
    end
  end
end
