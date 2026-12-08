# frozen_string_literal: true

require 'yaml'
require_relative 'agent_item_scan'
require_relative 'reviewer_field_patch'

module Shaka
  class Seam
    # Line-preserving patch for the version 1→2 contract rewrite: the version line and each
    # reviewer's `provider`/`model_family` lines, keeping comments, order, and every other key
    # untouched. Entries the patcher cannot map one-to-one abort with guidance instead of guessing.
    module VersionContractPatch
      MIGRATION_GUIDE = 'skills/shaka/references/migration.md'

      private

      # Items are patched last to first so a deleted line never shifts a pending item's numbers.
      def patch_contract(path, text, rewrites, field_rewrites = [])
        lines = patch_version!(path, text.lines)
        agent_item_ranges(path, lines, rewrites.size).each_with_index.to_a.reverse_each do |(range, index)|
          patch_agent_item!(lines, range, rewrites[index], path)
        end
        lines = lines.compact
        ReviewerFieldPatch.apply!(path, lines, field_rewrites)
        lines.join
      end

      def patch_version!(path, lines)
        found = lines.index { |line| line.chomp.match?(/\A\s*version\s*:\s*1\s*(#.*)?\z/) }
        unless found
          raise Error, "#{path} version line is not a plain `version: 1`; migrate it by hand, see " \
                       "#{MIGRATION_GUIDE}"
        end

        lines.dup.tap { |patched| patched[found] = lines[found].sub('1', '2') }
      end

      def agent_item_ranges(path, lines, count)
        return [] if count.zero?

        items = AgentItemScan.new(lines, list_start!(path, lines)).run
        unless items.size == count
          raise Error, "#{path} review.local_review_agents holds #{items.size} block items for " \
                       "#{count} entries; migrate it by hand, see #{MIGRATION_GUIDE}"
        end

        items
      end

      def list_start!(path, lines)
        start = lines.index { |line| line.chomp.match?(/\A\s*local_review_agents\s*:\s*(#.*)?\z/) }
        unless start
          raise Error, "#{path} review.local_review_agents is not a block list; migrate it by hand, see " \
                       "#{MIGRATION_GUIDE}"
        end

        start
      end

      def patch_agent_item!(lines, (first, last), rewrite, path)
        family, provider = find_entry_keys(lines, first, last, rewrite, path)
        head, other = [family, provider].sort
        lines[head] = entry_head(lines[head], rewrite)
        lines[other] = ReviewerFieldPatch.comment_only_line(lines[other])
      end

      # The surviving head line keeps the list marker, indentation, trailing comment, and line
      # ending; only `provider` or `model_family` becomes `cli`.
      def entry_head(line, rewrite)
        comment = ReviewerFieldPatch.trailing_comment(line)
        "#{head_prefix(line)}cli: #{rewrite[:entry]['cli']}#{comment}#{line_ending(line)}"
      end

      def line_ending(line) = line[/\r?\n\z/] || "\n"

      def find_entry_keys(lines, first, last, rewrite, path)
        found = scan_entry_keys(lines, first, last, rewrite, path)
        unless found[:family] && found[:provider]
          raise Error, "#{rewrite[:label]} lacks a plain `provider` and `model_family` line in #{path}; " \
                       "migrate it by hand, see #{MIGRATION_GUIDE}"
        end

        [found[:family], found[:provider]]
      end

      def scan_entry_keys(lines, first, last, rewrite, path)
        found = {}
        (first..last).each do |number|
          check_entry_line(lines[number], number, found, rewrite, path)
        end
        found
      end

      def check_entry_line(line, number, found, rewrite, path)
        return if skippable_line?(line)

        refuse_flow_style!(line, rewrite, path)
        found[:family] = number if line.match?(/\A\s*(?:-\s+)?model_family\s*:/)
        found[:provider] = number if line.match?(/\A\s*(?:-\s+)?provider\s*:/)
      end

      def skippable_line?(line) = line.nil? || line.strip.empty? || line.lstrip.start_with?('#')

      def refuse_flow_style!(line, rewrite, path)
        return unless ReviewerFieldPatch.strip_comment(line).match?(/[{}]/)

        raise Error, "#{rewrite[:label]} is not a block mapping in #{path}; migrate it by hand, see " \
                     "#{MIGRATION_GUIDE}"
      end

      # The surviving head line keeps the list marker and indentation, with any trailing comment.
      def head_prefix(line) = line[/\A\s*(?:-\s+)?/]

      def verify_patch!(path, patched, rewrites, field_rewrites = [])
        data = YAML.safe_load(patched)
        return if patch_matches?(data, rewrites, field_rewrites)

        raise Error, "#{path} rewrite does not map one-to-one onto the planned entries; nothing was " \
                     "written, migrate it by hand, see #{MIGRATION_GUIDE}"
      rescue Psych::Exception => e
        raise Error, "#{path} rewrite is not valid YAML (#{e.message.lines.first.strip}); nothing was written"
      end

      def patch_matches?(data, rewrites, field_rewrites)
        data.is_a?(Hash) && data['version'] == 2 && agents_match?(patch_agents(data), rewrites) &&
          ReviewerFieldPatch.match?(data, field_rewrites)
      end

      def agents_match?(agents, rewrites)
        return agents.nil? || agents == [] if rewrites.empty?

        agents.is_a?(Array) && agents.size == rewrites.size &&
          agents.each_with_index.all? { |entry, index| rewritten_entry_matches?(entry, rewrites[index][:entry]) }
      end

      def patch_agents(data) = data['review'].is_a?(Hash) ? data['review']['local_review_agents'] : nil

      def rewritten_entry_matches?(entry, planned)
        entry.is_a?(Hash) && entry['cli'] == planned['cli'] &&
          !entry.keys.intersect?(%w[provider model_family]) &&
          entry.except('cli') == planned.except('cli')
      end
    end
  end
end
