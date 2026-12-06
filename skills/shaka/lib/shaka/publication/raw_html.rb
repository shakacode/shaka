# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Refuses raw HTML tags and comments outside code in supplied publication prose so GitHub cannot
  # treat a bare tag such as `<pre>` as markup that swallows the rest of the section.
  module RawHtml
    # CommonMark §6.6 raw HTML: open/close tags, comments (including unclosed `<!--`),
    # declarations, CDATA, and processing instructions.
    TAG_NAME = /[A-Za-z][A-Za-z0-9-]*+/
    ATTR_NAME = /[A-Za-z_:][A-Za-z0-9_.:-]*+/
    ATTR_VALUE = /[^\s"'=<>`\0]++|'[^']*+'|"[^"]*+"/
    ATTRIBUTE = /(?>\s++#{ATTR_NAME}(?>\s*+=\s*+#{ATTR_VALUE})?+)/
    OPEN_TAG = %r{<#{TAG_NAME}#{ATTRIBUTE}*+\s*+/?>}
    CLOSE_TAG = %r{</#{TAG_NAME}\s*+>}
    OTHER_HTML = /<!--|<![A-Za-z]+[\s>]|<!\[CDATA\[|<\?/
    # CommonMark §4.6 types 1 & 6 start an HTML block on a line beginning with an open or close
    # block tag even when the line omits `>` (for example `<pre\n...` or `<div\n...`).
    BLOCK_TAGS = %w[
      address article aside base basefont blockquote body caption center col colgroup dd details
      dialog dir div dl dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6
      head header hr html iframe legend li link main menu menuitem nav noframes ol optgroup option
      p param pre script search section style summary table tbody td textarea tfoot th thead title
      tr track ul
    ].join('|')
    BLOCK_START = %r{^[ \t>]*</?(?:#{BLOCK_TAGS})(?:[\s/>]|\z)}i
    HTML_TOKEN = Regexp.union(OPEN_TAG, CLOSE_TAG, OTHER_HTML, BLOCK_START)

    # Fenced code blocks (` ``` ` / `~~~`, optionally indented or quoted) and inline code / escapes.
    FENCE_OPEN = /\A([ \t>]*)(`{3,}(?=[^`]*\z)|~{3,})/
    ESCAPED_OR_CODE = /\\[\x21-\x2F\x3A-\x40\x5B-\x60\x7B-\x7E]|(?<!`)(`+)(?!`).+?(?<!`)\1(?!`)/m

    # Helper-escaped, structured, or locator-only keys that are not rendered as raw Markdown prose.
    SKIP_TOP = %w[
      human_comments human_comment_summaries companion_results skills_used usage
      code_links checkpoint publisher_note wip_disclosure
    ].freeze
    SKIP_NESTED = {
      'details' => %w[summary],
      'risk_record' => %w[summary],
      'review_focus' => %w[path from to],
      'notes' => %w[path from to],
      'wip' => %w[task thread workspace]
    }.freeze

    module_function

    def refuse!(content)
      return unless content.is_a?(Hash)

      walk(content.except(*SKIP_TOP), 'content', nil)
    end

    def refuse_text!(text, path)
      return unless text.is_a?(String)

      tag = first_tag(text) or return
      snippet = tag.sub(/\A[ \t>]+/, '').lines.first.to_s.strip
      raise Error, "#{path} contains raw HTML `#{snippet}` outside code; wrap it in backticks " \
                   'or a fenced code block so GitHub does not parse it as HTML.'
    end

    def first_tag(text)
      paragraphs = strip_fences(text.gsub("\r\n", "\n")).split(/\n[ \t]*\n/)
      paragraphs.each do |paragraph|
        # Replacing code spans and backslash-escaped punctuation with NUL prevents adjacent
        # fragments (such as `foo<` + `` `bar` `` + `baz>`) from joining into a fake tag.
        match = paragraph.gsub(ESCAPED_OR_CODE, "\0")[HTML_TOKEN]
        return match if match
      end
      nil
    end

    def walk(value, path, container)
      case value
      when Hash then walk_hash(value, path, container)
      when Array then value.each_with_index { |item, index| walk(item, "#{path}[#{index}]", container) }
      when String then refuse_text!(value, path.delete_prefix('content.'))
      end
    end

    def walk_hash(hash, path, container)
      skipped = SKIP_NESTED.fetch(container, [])
      hash.each do |key, item|
        next if skipped.include?(key)

        walk(item, "#{path}.#{key}", key)
      end
    end

    # Drops closed fenced blocks; an unclosed fence stays visible so raw HTML inside it is caught.
    # Ending a blockquote also ends a quoted fence, so later unquoted lines stay visible.
    def strip_fences(text)
      out = []
      fence = nil
      buffered = []
      text.each_line { |line| fence = advance_fence(line, fence, buffered, out) }
      out.concat(buffered).join
    end

    def advance_fence(line, fence, buffered, out)
      if fence && quote_depth(line) < fence.first
        buffered.clear
        fence = nil
      end
      return continue_fence(line, fence, buffered) if fence

      open_fence(line, buffered, out)
    end

    def continue_fence(line, fence, buffered)
      buffered << line
      return fence unless closing_fence?(line, fence.last)

      buffered.clear
      nil
    end

    def open_fence(line, buffered, out)
      match = line.chomp.match(FENCE_OPEN)
      return (out << line) && nil unless match

      buffered.replace([line])
      [match[1].count('>'), match[2]]
    end

    def quote_depth(line) = line[/\A[ \t>]*/].count('>')

    def closing_fence?(line, marker)
      line.chomp.match?(/\A[ \t>]*#{marker}#{marker[0]}*[ \t]*\z/)
    end

    private_class_method :walk, :walk_hash, :strip_fences, :advance_fence, :continue_fence,
                         :open_fence, :quote_depth, :closing_fence?
  end
end
