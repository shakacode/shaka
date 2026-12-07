# frozen_string_literal: true

require 'yaml'
require_relative '../error'

module Shaka
  class Seam
    # Line-preserving patch for nested single-line `reviewer:` fields (such as `checkpoint.reviewer`
    # and `pr_description.opening_check.reviewer`) during the version 1->2 contract upgrade.
    class ReviewerFieldPatch
      MIGRATION_GUIDE = 'skills/shaka/references/migration.md'

      COMMENT = /(?:\s+|(?<=["']))#[^\r\n]*/

      def self.strip_comment(text) = text.sub(/(?:\A|\s+|(?<=["']))#[^\r\n]*/, '')

      def self.trailing_comment(line) = line[COMMENT]&.strip&.then { |comment| " #{comment}" } || ''

      def self.comment_only_line(line)
        comment = trailing_comment(line)
        "#{line[/\A\s*/]}#{comment.lstrip}#{line[/\r?\n\z/] || "\n"}" unless comment.empty?
      end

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
        root = Psych.parse(@lines.join)&.root
        field_rewrites.each { |rewrite| patch_field!(root, rewrite) }
      rescue Psych::Exception => e
        raise Error, "#{@path} rewrite is not valid YAML (#{e.message.lines.first.strip}); nothing was written"
      end

      private

      def patch_field!(root, rewrite)
        key_node, value_node = locate_scalar!(root, rewrite)
        line = value_node && @lines[value_node.start_line]
        unless single_line_scalar?(key_node, value_node, line)
          raise Error, "#{rewrite[:label]} lacks a plain block `reviewer` line in #{@path}; " \
                       "migrate it by hand, see #{MIGRATION_GUIDE}"
        end

        suffix = line[value_node.end_column..]
        separator = suffix.start_with?('#') ? ' ' : ''
        @lines[value_node.start_line] = "#{line[0...value_node.start_column]}#{rewrite[:to]}#{separator}#{suffix}"
      end

      def locate_scalar!(root, rewrite)
        node = root
        key_node = nil
        rewrite[:path_keys].each do |key|
          refuse_non_block!(node, rewrite)
          key_node, node = find_pair(node, key)
          break unless node
        end
        [key_node, node]
      end

      def refuse_non_block!(node, rewrite)
        return if node.is_a?(Psych::Nodes::Mapping) && node.style == Psych::Nodes::Mapping::BLOCK

        raise Error, "#{rewrite[:label]} is not a block mapping in #{@path}; " \
                     "migrate it by hand, see #{MIGRATION_GUIDE}"
      end

      def find_pair(mapping, key)
        matches = mapping.children.each_slice(2).select { |k, _| k.is_a?(Psych::Nodes::Scalar) && k.value == key }
        matches.size == 1 ? matches.first : [nil, nil]
      end

      # Accepts plain or quoted single-line scalars without anchors or tags; the patch replaces
      # the scalar span (including any quotes) with the unquoted CLI name.
      def single_line_scalar?(key_node, value_node, line)
        return false unless key_node && value_node.is_a?(Psych::Nodes::Scalar) && line

        value_node.anchor.nil? && value_node.tag.nil? &&
          [key_node.start_line, key_node.end_line, value_node.start_line, value_node.end_line].uniq.size == 1
      end
    end
  end
end
