# frozen_string_literal: true

require_relative '../error'
require_relative 'text'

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

    # Lines that start a new CommonMark block and cannot be spanned by an inline code span.
    ATX_OR_BREAK = /\A(?:[ \t]*\z| {0,3}\#{1,6}(?:[ \t]|\z)| {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*\z)/
    # Only escapes that affect code spans or raw HTML (`\\`, `\<`, `\``) are masked; leaving other
    # escapes (such as `\_`) intact keeps `<span title=a\_b>` recognizable as a raw HTML tag.
    ESCAPED_OR_CODE = /\\[<`\\]|(?<!`)(`+)(?!`).+?(?<!`)\1(?!`)/m
    # Inline Markdown link destinations in angle brackets (`[README](<README>)`), keeping link text checked.
    ANGLE_LINK = /(\[[^\]\r\n]*\])\(<[^>\r\n]*>(?=\s|\))/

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
    # Table renderers pass cells through PublicationText.table_cell, which doubles backslashes
    # outside code spans so `\<br>` in input becomes `\\<br>` (raw HTML) in emitted Markdown.
    TABLE_CELL_CONTAINERS = %w[table steps_besides_merging wip].freeze

    # Strips only closed CommonMark fenced code blocks (respecting 0-3 space top-level indent,
    # blockquote depth, and list-nested/quoted fences) so indented code cannot hide raw HTML.
    class FenceStripper
      Fence = Struct.new(:outer_q, :min_indent, :inner_q, :marker)
      QUOTE = /\A(?: {0,3}> ?)+/
      LIST_MARKER = /\A( *)(?:[-+*]|\d{1,9}[.)])( +)/
      FENCE_MARKER = /\A(`{3,}(?=[^`]*\z)|~{3,})/

      def self.call(text) = new.call(text)

      def initialize
        @out = []
        @buffered = []
        @fence = nil
        @list_indent = 0
      end

      def call(text)
        text.each_line { |line| step(line) }
        @out.concat(@buffered).join
      end

      private

      def step(line)
        text = line.chomp
        if @fence
          outer_q, rest = split_quotes(text, max: @fence.outer_q)
          return continue_fence(line, outer_q, rest) unless container_ended?(outer_q, rest)

          close_ended_fence(outer_q)
        end
        open_or_keep(line, *split_quotes(text))
      end

      def container_ended?(outer_q, rest)
        return true if outer_q < @fence.outer_q

        body = peel_list_indent(rest, @fence.min_indent)
        return true unless body

        @fence.inner_q.positive? && split_quotes(body).first < @fence.inner_q
      end

      def peel_list_indent(rest, min_indent)
        return rest if min_indent.zero? || rest.strip.empty?
        return nil if leading_spaces(rest) < min_indent

        rest[min_indent..]
      end

      def close_ended_fence(outer_q)
        @list_indent = 0 if outer_q < @fence.outer_q
        @buffered.clear
        @fence = nil
      end

      def continue_fence(line, outer_q, rest)
        @buffered << line
        return unless closing_fence?(outer_q, rest)

        @buffered.clear
        @fence = nil
      end

      def open_or_keep(line, outer_q, rest)
        opened = opened_fence(outer_q, rest)
        if opened
          @buffered.replace([line])
          @fence = opened
        else
          @out << line
        end
      end

      def opened_fence(outer_q, rest)
        if (match = rest.match(LIST_MARKER)) && match[1].length <= @list_indent + 3
          return list_item_fence(outer_q, match)
        end

        update_list_indent(rest)
        indent = leading_spaces(rest)
        return nil unless indent <= @list_indent + 3

        marker = rest[indent..][FENCE_MARKER, 1]
        marker ? Fence.new(outer_q, @list_indent, 0, marker) : nil
      end

      # Five or more spaces after a list marker begin an indented code block, not a fence.
      def list_item_fence(outer_q, match)
        indented_code = match[2].length >= 5
        @list_indent = match[0].length - (indented_code ? match[2].length - 1 : 0)
        return nil if indented_code

        inner_q, after_quote = split_quotes(match.post_match)
        marker = fence_at(after_quote, 3)
        marker ? Fence.new(outer_q, @list_indent, inner_q, marker) : nil
      end

      def fence_at(text, max_indent)
        indent = leading_spaces(text)
        text[indent..][FENCE_MARKER, 1] if indent <= max_indent
      end

      def update_list_indent(rest)
        @list_indent = 0 if !rest.strip.empty? && leading_spaces(rest) < @list_indent
      end

      def closing_fence?(outer_q, rest)
        return false unless outer_q == @fence.outer_q

        body = @fence.min_indent.positive? ? rest[@fence.min_indent..] : rest
        return false unless body

        inner_q, after_quote = split_quotes(body)
        return false unless inner_q == @fence.inner_q

        indent = leading_spaces(after_quote)
        indent <= 3 && after_quote[indent..].match?(/\A#{@fence.marker}#{@fence.marker[0]}*[ \t]*\z/)
      end

      def split_quotes(text, max: nil)
        return [0, text] if max&.zero?

        prefix = text[max ? /\A(?: {0,3}> ?){0,#{max}}/ : QUOTE].to_s
        [prefix.count('>'), text.delete_prefix(prefix)]
      end

      def leading_spaces(text) = text[/\A */].length
    end

    module_function

    def refuse!(content)
      return unless content.is_a?(Hash)

      walk(content.except(*SKIP_TOP), 'content', nil, table_cell: false)
    end

    def refuse_text!(text, path)
      return unless text.is_a?(String)

      tag = first_tag(text) or return
      snippet = tag.sub(/\A[ \t>]+/, '').lines.first.to_s.strip
      raise Error, "#{path} contains raw HTML `#{snippet}` outside code; wrap it in backticks " \
                   'or a fenced code block so GitHub does not parse it as HTML.'
    end

    def first_tag(text)
      chunks(FenceStripper.call(text.gsub("\r\n", "\n"))).each do |chunk|
        # Replacing code spans, escapes, and angle link destinations with NUL prevents adjacent
        # fragments (such as `foo<` + `` `bar` `` + `baz>`) from joining into a fake tag.
        match = chunk.gsub(ESCAPED_OR_CODE, "\0").gsub(ANGLE_LINK, "\\1\0")[HTML_TOKEN]
        return match if match
      end
      nil
    end

    # Keeps ATX headings, thematic breaks, and HTML block-start lines in their own chunks so an
    # unclosed backtick on a preceding line cannot pair across a block boundary and mask raw HTML.
    def chunks(text)
      text.each_line.slice_when { |before, after| block_line?(before) || block_line?(after) }.map(&:join)
    end

    def block_line?(line)
      stripped = line.chomp
      stripped.match?(ATX_OR_BREAK) || stripped.match?(BLOCK_START)
    end

    def walk(value, path, container, table_cell:)
      case value
      when Hash then walk_hash(value, path, container, table_cell:)
      when Array then value.each_with_index { |item, index| walk(item, "#{path}[#{index}]", container, table_cell:) }
      when String
        rendered = table_cell ? PublicationText.table_cell(value) : value
        refuse_text!(rendered, path.delete_prefix('content.'))
      end
    end

    def walk_hash(hash, path, container, table_cell:)
      skipped = SKIP_NESTED.fetch(container, [])
      hash.each do |key, item|
        next if skipped.include?(key)

        nested_cell = table_cell || TABLE_CELL_CONTAINERS.include?(key)
        walk(item, "#{path}.#{key}", key, table_cell: nested_cell)
      end
    end

    private_class_method :chunks, :block_line?, :walk, :walk_hash
  end
end
