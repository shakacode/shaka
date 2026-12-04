# frozen_string_literal: true

require_relative '../publication/usage_details'

module Shaka
  # Renders the usage details block the stop hook swaps into a published description.
  module UsageDetailsBlock
    def self.markdown(spec) = from_detail(UsageDetails.new(spec).detail)

    def self.from_detail(rendered)
      summary = PublicationText.summary_text(rendered['summary'], 'details summary')
      "<details>\n<summary>#{summary}</summary>\n\n#{rendered['body']}\n\n</details>"
    end

    OPENING = "<details>\n<summary>#{UsageDetails::SUMMARY}".freeze

    def self.range(region)
      start = region.index(OPENING)
      return unless start && region.index(OPENING, start + OPENING.length).nil?

      finish = details_end(region, start)
      (start...finish) if finish
    end

    def self.replace(region, block)
      indices = range(region)
      return unless indices

      region.dup.tap { |text| text[indices] = block }
    end

    def self.details_end(text, start)
      depth = 0
      index = start
      while (match = text.match(%r{<details>|</details>}, index))
        depth += match[0] == '<details>' ? 1 : -1
        return match.end(0) if depth.zero?

        index = match.end(0)
      end
      nil
    end
  end
end
