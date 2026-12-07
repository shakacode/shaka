# frozen_string_literal: true

require_relative '../error'

module Shaka
  class Seam
    # Line-preserving patch for nested single-line `reviewer:` fields (such as `checkpoint.reviewer`
    # and `pr_description.opening_check.reviewer`) during the version 1->2 contract upgrade.
    class ReviewerFieldPatch
      MIGRATION_GUIDE = 'skills/shaka/references/migration.md'
      MAPPING_LINE = /\A(\s*)([A-Za-z0-9_]+)\s*:([^\r\n]*)\r?\n?\z/

      def self.strip_comment(text) = text.sub(/(?:\A|\s+)#[^\r\n]*/, '')

      def self.trailing_comment(line) = line[/\s+#[^\r\n]*/]&.strip&.then { |comment| " #{comment}" } || ''

      def self.apply!(path, lines, field_rewrites)
        new(path, lines).apply!(field_rewrites) unless field_rewrites.empty?
      end

      def self.match?(data, field_rewrites)
        field_rewrites.all? do |item|
          item[:path_keys].reduce(data) { |node, key| node.is_a?(Hash) ? node[key] : nil } == item[:to]
        end
      end

      def initialize(path, lines)
        @path = path
        @lines = lines
      end

      def apply!(field_rewrites)
        field_rewrites.each { |rewrite| patch_field!(rewrite) }
      end

      private

      def patch_field!(rewrite)
        index = find_field_line(rewrite[:path_keys], rewrite)
        unless index
          raise Error, "#{rewrite[:label]} lacks a plain block `reviewer` line in #{@path}; " \
                       "migrate it by hand, see #{MIGRATION_GUIDE}"
        end

        @lines[index] = rewritten_line(@lines[index], rewrite[:to])
      end

      def find_field_line(path_keys, rewrite)
        stack = []
        @lines.each_with_index do |line, index|
          next if skippable?(line)

          match = line.match(MAPPING_LINE)
          next unless match

          update_stack(stack, match[1].length, match[2], match[3], rewrite)
          return index if stack.map(&:last) == path_keys
        end
        nil
      end

      def update_stack(stack, indent, key, rest, rewrite)
        stack.pop while stack.any? && stack.last.first >= indent
        stack << [indent, key]
        return unless stack.map(&:last) == rewrite[:path_keys][0, stack.size]

        return unless self.class.strip_comment(rest).match?(/[{}]/)

        raise Error, "#{rewrite[:label]} is not a block mapping in #{@path}; " \
                     "migrate it by hand, see #{MIGRATION_GUIDE}"
      end

      def rewritten_line(line, cli)
        indent = line[/\A\s*/]
        ending = line[/\r?\n\z/] || "\n"
        "#{indent}reviewer: #{cli}#{self.class.trailing_comment(line)}#{ending}"
      end

      def skippable?(line) = line.nil? || line.strip.empty? || line.lstrip.start_with?('#')
    end
  end
end
