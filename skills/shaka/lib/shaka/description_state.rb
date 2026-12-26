# frozen_string_literal: true

require_relative 'published_results'

module Shaka
  # Recognizes a description's shape. This says nothing about authorship or whether the checks passed.
  module DescriptionState
    RECOVERY = 'Save the original body. For hand-added delimiters, remove them first, keeping all author text. ' \
               'For damaged Shaka output, restore the last intact region with its usage records and archive ' \
               'references from edit history. Preserve later edits outside it. If unsure, stop and ask the owner.'
    CURRENT = /^#{Regexp.escape(VerificationLine::MARKER)}\n#{Regexp.escape(VerificationLine::LABEL)} \S/
    LEGACY_LINE = /\A#{Regexp.escape(VerificationLine::LABEL)} \S/

    module_function

    def read(body)
      text = body.to_s.gsub("\r\n", "\n")
      return :absent unless text.include?(Publishing::OPEN_MARK) || text.include?(Publishing::CLOSE_MARK)

      region = Publishing.managed_region(text)
      return :malformed unless region

      verification(region)
    end

    def verification(region)
      case region.scan(VerificationLine::MARKER).size
      when 0 then return :recognized if legacy?(region)
      when 1 then return :recognized if CURRENT.match?(region)
      end
      :malformed
    end

    # Older writers repeated the result under Verification and at the top of a closed evidence fold.
    # A quoted fold alone cannot authorize replacement of the surrounding text.
    def legacy?(region)
      fold = region.match(PublishedResults::FOLD)
      return false unless fold && LEGACY_LINE.match?(fold.post_match) && fold.post_match.include?('</details>')

      line = fold.post_match.lines.first.chomp
      fold.pre_match.include?("\n## Verification\n\n#{line}\n")
    end

    # Guard the full description command, leaving archive maintenance free to rewrite usage records alone.
    def publish(timings, github, **)
      result = timings.publish(github, **) do |pull|
        verify!(pull['body'], existing: true)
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
