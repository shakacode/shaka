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

    # Backslash-escaped ASCII punctuation (`\<`, `\``) and inline code spans (`...`, ``...``).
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
    # Table renderers pass cells through PublicationText.table_cell, which doubles backslashes
    # outside code spans so `\<br>` in input becomes `\\<br>` (raw HTML) in emitted Markdown.
    TABLE_CELL_CONTAINERS = %w[table steps_besides_merging wip].freeze

    # Strips only closed CommonMark fenced code blocks (respecting 0-3 space top-level indent,
    # blockquote depth, and list-nested fences) so 4-space indented code lines cannot hide raw HTML.
    class FenceStripper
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
        quotes, rest = split_quotes(line.chomp)
        close_if_container_ended(quotes, rest)
        return continue_fence(line, quotes, rest) if @fence

        open_or_keep(line, quotes, rest)
      end

      def close_if_container_ended(quotes, rest)
        return unless @fence

        q_depth, min_indent, = @fence
        ended = quotes < q_depth || (min_indent.positive? && !rest.strip.empty? && leading_spaces(rest) < min_indent)
        return unless ended

        @buffered.clear
        @fence = nil
        @list_indent = 0 if quotes < q_depth
      end

      def continue_fence(line, quotes, rest)
        @buffered << line
        return unless closing_fence?(quotes, rest)

        @buffered.clear
        @fence = nil
      end

      def open_or_keep(line, quotes, rest)
        marker, min_indent = opened_fence(rest)
        if marker
          @buffered.replace([line])
          @fence = [quotes, min_indent, marker]
        else
          @out << line
        end
      end

      def opened_fence(rest)
        if (match = rest.match(LIST_MARKER)) && match[1].length <= @list_indent + 3
          return list_item_fence(match)
        end

        update_list_indent(rest)
        indent = leading_spaces(rest)
        return nil unless indent <= @list_indent + 3

        marker = rest[indent..][FENCE_MARKER, 1]
        marker ? [marker, @list_indent] : nil
      end

      def list_item_fence(match)
        spaces = match[2].length >= 5 ? 1 : match[2].length
        @list_indent = match[0].length - match[2].length + spaces
        marker = match.post_match[FENCE_MARKER, 1]
        marker ? [marker, @list_indent] : nil
      end

      def update_list_indent(rest)
        return if rest.strip.empty?

        @list_indent = 0 if leading_spaces(rest) < @list_indent
      end

      def closing_fence?(quotes, rest)
        q_depth, min_indent, marker = @fence
        return false unless quotes == q_depth

        indent = leading_spaces(rest)
        indent <= min_indent + 3 && rest[indent..].match?(/\A#{marker}#{marker[0]}*[ \t]*\z/)
      end

      def split_quotes(text)
        prefix = text[QUOTE].to_s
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
      paragraphs = FenceStripper.call(text.gsub("\r\n", "\n")).split(/\n[ \t]*\n/)
      paragraphs.each do |paragraph|
        # Replacing code spans and backslash-escaped punctuation with NUL prevents adjacent
        # fragments (such as `foo<` + `` `bar` `` + `baz>`) from joining into a fake tag.
        match = paragraph.gsub(ESCAPED_OR_CODE, "\0")[HTML_TOKEN]
        return match if match
      end
      nil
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

    private_class_method :walk, :walk_hash
  end
end
