# frozen_string_literal: true

require 'strscan'
require_relative '../error'
require_relative 'text'

module Shaka
  # Refuses raw HTML tags and comments outside code in supplied publication prose so GitHub cannot
  # treat a bare tag such as `<pre>` as markup that swallows the rest of the section.
  # Uses a bounded Ruby stdlib scanner (no Markdown parser gem): handles top-level, blockquote,
  # and single-level list fences; multi-level container nesting (such as a blockquote inside a
  # list item or nested list dedents) is intentionally out of scope.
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
    BLOCK_START = %r{\A[ \t>]*</?(?:#{BLOCK_TAGS})(?:[\s/>]|\z)}i

    # Lines that start or terminate a CommonMark block and cannot be spanned by an inline code span:
    # blank lines, ATX headings, Setext underlines, thematic breaks, and list items.
    BREAK_BODY = /[ \t]*\z| {0,3}\#{1,6}(?:[ \t]|\z)| {0,3}(?:=+|-+)[ \t]*\z| {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*\z/
    ATX_OR_BREAK = /\A(?: {0,3}> ?)*(?:#{BREAK_BODY})/
    LIST_START = /\A(?: {0,3}> ?)* {0,3}(?:[-+*]|\d{1,9}[.)])[ \t]/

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

    # Strips closed CommonMark fenced code blocks (top-level 0-3 space indent, blockquotes, and
    # single-level list fences), emitting a blank line where a closed fence is dropped so adjacent
    # paragraphs cannot pair backticks across the removed block.
    class FenceStripper
      Fence = Struct.new(:quotes, :min_indent, :marker)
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
          body = fence_body(text)
          return continue_fence(line, body) if body

          @list_indent = 0 if split_quotes(text, max: @fence.quotes).first < @fence.quotes
          drop_fence
        end
        open_or_keep(line, *split_quotes(text))
      end

      def fence_body(text)
        quotes, rest = split_quotes(text, max: @fence.quotes)
        return nil if quotes < @fence.quotes
        return '' if rest.strip.empty?
        return rest if @fence.min_indent.zero?

        rest[@fence.min_indent..] if rest[/\A */].length >= @fence.min_indent
      end

      def continue_fence(line, body)
        @buffered << line
        drop_fence if body.match?(/\A {0,3}#{@fence.marker}#{@fence.marker[0]}*[ \t]*\z/)
      end

      def drop_fence
        @out << "\n"
        @buffered.clear
        @fence = nil
      end

      def open_or_keep(line, quotes, rest)
        if (@fence = opened_fence(quotes, rest))
          @buffered.replace([line])
        else
          @out << line
        end
      end

      def opened_fence(quotes, rest)
        if (match = rest.match(LIST_MARKER)) && match[1].length <= @list_indent + 3
          return list_item_fence(quotes, match)
        end

        @list_indent = 0 if !rest.strip.empty? && rest[/\A */].length < @list_indent
        marker = fence_at(rest, @list_indent + 3)
        marker ? Fence.new(quotes, @list_indent, marker) : nil
      end

      # Five or more spaces after a list marker begin an indented code block, not a fence.
      def list_item_fence(quotes, match)
        indented = match[2].length >= 5
        @list_indent = match[0].length - (indented ? match[2].length - 1 : 0)
        marker = indented ? nil : fence_at(match.post_match, 3)
        marker ? Fence.new(quotes, @list_indent, marker) : nil
      end

      def fence_at(text, max_indent)
        indent = text[/\A */].length
        text[indent..][FENCE_MARKER, 1] if indent <= max_indent
      end

      def split_quotes(text, max: nil)
        return [0, text] if max&.zero?

        prefix = text[max ? /\A(?: {0,3}> ?){0,#{max}}/ : QUOTE].to_s
        [prefix.count('>'), text.delete_prefix(prefix)]
      end
    end

    # Single-pass left-to-right inline scanner for one block chunk: skips backslash escapes that
    # affect HTML/code/links, CommonMark backtick code spans, and angle-bracketed link destinations
    # (`[label](<dest>)`) while catching raw HTML before any later backtick (e.g. inside attributes).
    module InlineScanner
      INLINE_HTML = Regexp.union(OPEN_TAG, CLOSE_TAG, OTHER_HTML)
      ESCAPE = /\\[<`\[\]\\]/
      ANGLE_DEST = /\([ \t]*<[^<>\r\n]*>(?:[ \t]+(?:"[^"\r\n]*"|'[^'\r\n]*'|\([^)\r\n]*\)))?[ \t]*\)/
      PLAIN = /[^\\`\[\]<]+/

      module_function

      def call(chunk)
        scanner = StringScanner.new(chunk)
        bracket_depth = 0
        until scanner.eos?
          token = step(scanner, bracket_depth)
          return token if token.is_a?(String)

          bracket_depth = token
        end
        nil
      end

      def step(scanner, bracket_depth)
        return bracket_depth if scanner.skip(PLAIN) || scanner.skip(ESCAPE)
        return skip_code_span(scanner, bracket_depth) if scanner.peek(1) == '`'
        return scan_tag(scanner, bracket_depth) if scanner.peek(1) == '<'

        scan_bracket(scanner, bracket_depth)
      end

      def skip_code_span(scanner, bracket_depth)
        ticks = scanner.scan(/`+/)
        pos = scanner.pos
        while scanner.skip_until(/(`+)/)
          return bracket_depth if scanner[1].length == ticks.length
        end
        scanner.pos = pos
        bracket_depth
      end

      def scan_tag(scanner, bracket_depth)
        match = scanner.scan(INLINE_HTML)
        return match if match

        scanner.getch
        bracket_depth
      end

      def scan_bracket(scanner, bracket_depth)
        char = scanner.getch
        return bracket_depth + 1 if char == '['
        return bracket_depth unless char == ']' && bracket_depth.positive?

        scanner.scan(ANGLE_DEST)
        bracket_depth - 1
      end

      private_class_method :step, :skip_code_span, :scan_tag, :scan_bracket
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
        match = chunk[BLOCK_START] || InlineScanner.call(chunk)
        return match if match
      end
      nil
    end

    # Keeps ATX headings, Setext underlines, thematic breaks, HTML block-start lines, and list
    # items apart so an unclosed backtick on one block cannot pair across a boundary.
    def chunks(text)
      text.each_line.slice_when do |before, after|
        block_line?(before) || block_line?(after) || after.chomp.match?(LIST_START)
      end.map(&:join)
    end

    def block_line?(line)
      stripped = line.chomp
      stripped.match?(ATX_OR_BREAK) || stripped.match?(BLOCK_START)
    end

    def walk(value, path, container, table_cell:)
      case value
      when Hash then walk_hash(value, path, container, table_cell:)
      when Array then walk_array(value, path, container, table_cell:)
      when String
        rendered = table_cell ? PublicationText.table_cell(value) : value
        refuse_text!(rendered, path.delete_prefix('content.'))
      end
    end

    def walk_array(items, path, container, table_cell:)
      return walk_table_rows(items, path) if container == 'rows'

      items.each_with_index { |item, index| walk(item, "#{path}[#{index}]", container, table_cell:) }
    end

    # Publication#table_row stringifies each cell with `to_s`, so non-String cells (such as hashes)
    # must be checked as the exact text that reaches Markdown.
    def walk_table_rows(rows, path)
      rows.each_with_index do |row, row_index|
        next unless row.is_a?(Array)

        row.each_with_index do |cell, cell_index|
          refuse_text!(PublicationText.table_cell(cell.to_s),
                       "#{path.delete_prefix('content.')}[#{row_index}][#{cell_index}]")
        end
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

    private_class_method :chunks, :block_line?, :walk, :walk_array, :walk_table_rows, :walk_hash
  end
end
