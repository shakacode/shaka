# frozen_string_literal: true

require_relative 'published_results'
require_relative 'github/usage_archive'
require_relative 'publication/raw_html'
require_relative 'usage/usage_records'
require_relative 'handoff/wip_note'

module Shaka
  # Recognizes a description's shape. This says nothing about authorship or whether the checks passed.
  module DescriptionState
    RECOVERY = 'For intact WIP predating Verification, resume the owning task to refresh the description. ' \
               'Save the original body. Close open code fences and comments before the region. ' \
               'For hand-added delimiters, remove them first, keeping all author text. ' \
               'For damaged Shaka output, restore the last intact region with its usage records and archive ' \
               'references from edit history. Preserve later edits outside it. If unsure, stop and ask the owner.'
    CURRENT = /^#{Regexp.escape(VerificationLine::MARKER)}\n#{Regexp.escape(VerificationLine::LABEL)} \S/
    LEGACY_LINE = /\A#{Regexp.escape(VerificationLine::LABEL)} \S/

    ROUTINE_TITLE = %r{\A<details>\n<summary>Validation passed; local review completed at \h{7}</summary>\n\n}
    ROUTINE = %r{#{ROUTINE_TITLE}#{Regexp.escape(VerificationLine::LABEL)} \S[^\n]*\n\n</details>$}

    module_function

    def read(body)
      text = body.to_s.gsub("\r\n", "\n")
      return :absent unless text.include?(Publishing::OPEN_MARK) || text.include?(Publishing::CLOSE_MARK)

      region = visible_region(text)
      region ? verification(region) : :malformed
    end

    def visible_region(text)
      region = UsageArchive.new(nil).checked_region(text)
      return unless region && intact_usage?(region)

      Publishing.managed_region(VisibleText.call(text))&.sub(/\A#{UsageArchiveReferences::INVENTORY}/o, '')
    rescue Error, JSON::ParserError
      nil
    end

    def intact_usage?(region)
      count = region.scan(UsageRecords::BEGIN_PREFIX).size
      count == region.scan(UsageRecords::END_MARK).size && count == UsageRecords.text_records(region).size
    end

    # Use the same list and quote rules as publication. An unclosed fence hides
    # its buffered lines here, while raw HTML validation inspects them for tags.
    class VisibleText < RawHtml::FenceStripper
      def call(text)
        text.each_line { step(it) }
        @out.join
      end

      private

      def open_or_keep(line, quotes, rest)
        return @out << html_line(line) if !@comment && (@html_end || block_start?(line))
        return super unless @comment || (line.match?(/\A {0,3}<!--/) && !line.include?('-->'))

        @comment = !line.include?('-->')
        @out << "\n"
      end

      def block_start?(line) = line.match?(/\A {0,3}</) && RawHtml::BLOCK_START.match?(line)

      # In a top-level HTML block, fence characters are literal until the block ends.
      def html_line(line)
        unless @html_end
          tag = line[/\A {0,3}<(pre|script|style|textarea)(?=[\s>])/i, 1]
          @literal = tag
          @html_end = tag ? %r{</#{tag}>}i : /\A\s*\z/
        end
        @html_end = nil if @html_end.match?(line)
        @literal ? "\n" : line
      end
    end

    def verification(region)
      case region.scan(VerificationLine::MARKER).size
      when 0 then return :recognized if legacy?(region)
      when 1 then return :recognized if CURRENT.match?(region)
      end
      :malformed
    end

    # Before the marker, successful runs could summarize the full result under Verification.
    # Earlier writers put the line directly under Verification or inside its first details block.
    def closed_disclosures?(region)
      depth = 0
      region.scan(%r{^</?details>$}).each do |tag|
        depth += tag == '<details>' ? 1 : -1
        return false if depth.negative?
      end
      depth.zero?
    end

    def legacy?(region)
      return false unless region.start_with?("\n🤖 ") && closed_disclosures?(region)

      return before_metrics?(region) unless region.include?("\n## Shaka metrics\n")

      fold = region.match(PublishedResults::FOLD)
      fold && region.include?("\n## Verification\n\n") && LEGACY_LINE.match?(fold.post_match) &&
        fold.post_match.include?("\n</details>")
    end

    def before_metrics?(region)
      opening, _, verification = region.partition("\n## Verification\n\n")
      return false unless opening.include?("\n## Intent\n") && opening.include?("\n## Summary\n")

      result, _, settings = verification.partition("<details>\n<summary>Shaka settings used</summary>")
      return false unless settings.include?("\n</details>") && closed_disclosures?(result)
      return true if LEGACY_LINE.match?(result)

      ROUTINE.match?(result)
    end

    # A task predating Verification can resume via description. It cannot pass evidence or enter polish.
    def early_wip?(pull)
      repo = pull.dig('head', 'repo', 'full_name')
      return false unless repo && repo == pull.dig('base', 'repo', 'full_name')

      body = pull['body'].to_s.gsub("\r\n", "\n")
      region = visible_region(body)
      return false if region.to_s.include?(VerificationLine::MARKER)

      region.to_s.start_with?("\n🤖 ") && region.include?("\n## Evidence and cost\n") &&
        region.include?(UsageRecords::BEGIN_PREFIX) && Handoff::WipNote.extract(body)
    end

    def carry(content, pull)
      carried, stats = UsageRecords.carry_from(content, pull)
      if stats['dropped'].positive? || (early_wip?(pull) && (stats['retained'] + stats['replaced']).zero?)
        raise Error, 'Restore incomplete usage records before refreshing this description.'
      end

      [carried, stats]
    end

    # Guard the full description command, leaving archive maintenance free to rewrite usage records alone.
    def publish(timings, github, **)
      result = timings.publish(github, **) do |pull|
        verify!(pull['body'], existing: true) unless early_wip?(pull)
        yield pull
      end
      verify!(result['body'])
      result
    end

    def verify!(body, existing: false)
      state = read(body)
      return if state == :recognized || (existing && state == :absent)

      raise Error, "Shaka description is #{state}. #{RECOVERY}"
    end
  end
end
