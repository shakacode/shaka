# frozen_string_literal: true

require 'open3'
require 'yaml'
require_relative '../error'
require_relative '../reviewer_selection'
require_relative '../repository_config/review_schema'
require_relative '../executable_file'
require_relative 'check_report'

module Shaka
  class Seam
    # Upgrades the worktree's own version 1 Shaka contract to version 2 in place: `seam migrate
    # --root DIR` plans the rewrite, and `--apply` writes it. A predecessor migration still
    # needs `--from-ref`. The rewrite renames each reviewer's `model_family` to `cli` and drops
    # `provider`; it refuses an entry whose pair is not supported instead of guessing a CLI, and
    # it refuses to guess at flow-style or otherwise exotic entries. Comments and key order are
    # preserved; entries the patcher cannot map one-to-one abort the upgrade with guidance.
    module VersionUpgrade
      MIGRATION_GUIDE = 'skills/shaka/references/migration.md'

      def upgrade_self
        path = Configuration.path(root, :CONTRACT)
        plan = upgrade_plan(path)
        return CheckReport.emit(plan_report(path, plan)) unless @options[:apply]

        apply_upgrade(path, plan)
      end

      private

      def upgrade_plan(path)
        text = read_contract(path)
        rewrites = agent_entries(path, parse_contract(path, text)).each_with_index.map do |entry, index|
          rewrite_entry(path, entry, index)
        end
        patched = patch_contract(path, text, rewrites)
        verify_patch!(path, patched, rewrites)
        { text:, patched:, rewrites: }
      end

      def read_contract(path)
        File.read(path, encoding: 'UTF-8')
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
      end

      def parse_contract(path, text)
        data = YAML.safe_load(text)
        raise Error, "#{path} is not a version 1 Shaka contract; nothing to migrate" unless
          data.is_a?(Hash) && data['version'] == 1

        data
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message.lines.first.strip}"
      end

      def agent_entries(path, data)
        review = data['review']
        raise Error, "#{path} has no review.local_review_agents to migrate" unless
          review.is_a?(Hash) && review['local_review_agents'].is_a?(Array)

        review['local_review_agents']
      end

      def rewrite_entry(path, entry, index)
        label = "#{path} review.local_review_agents[#{index}]"
        rewritten = RepositoryConfig::ReviewSchema.upgrade_entry!(entry, label)
        pair = "#{entry['provider'].to_s.strip.downcase}/#{entry['model_family'].to_s.strip.downcase}"
        { label:, from: pair, entry: rewritten }
      end

      # A line-preserving patch: the version line and each agent item's `provider`/`model_family`
      # lines, keeping comments, order, and every other key untouched. Items are patched last to
      # first so a deleted line never shifts a pending item's line numbers.
      def patch_contract(path, text, rewrites)
        lines = patch_version!(path, text.lines)
        items = agent_item_ranges(path, lines, rewrites.size)
        items.each_with_index.to_a.reverse_each do |(range, index)|
          patch_agent_item!(lines, range, rewrites[index], path)
        end
        lines.compact.join
      end

      def patch_version!(path, lines)
        found = lines.index { |line| line.match?(/\A\s*version\s*:\s*1\s*(#.*)?\z/) }
        raise Error, "#{path} version line is not a plain `version: 1`; migrate it by hand, see " \
                     "#{MIGRATION_GUIDE}" unless found

        lines.dup.tap { |patched| patched[found] = lines[found].sub('1', '2') }
      end

      def agent_item_ranges(path, lines, count)
        start = lines.index { |line| line.match?(/\A\s*local_review_agents\s*:\s*(#.*)?\z/) }
        raise Error, "#{path} review.local_review_agents is not a block list; migrate it by hand, see " \
                     "#{MIGRATION_GUIDE}" unless start

        indent = nil
        items = []
        current = nil
        lines.each_with_index do |line, number|
          next if number <= start || line.strip.empty? || line.lstrip.start_with?('#')

          if line.match?(/\A\s*-\s/)
            indent ||= line[/\A\s*/].length
            break if line[/\A\s*/].length != indent

            items << [number, number]
            current = items.last
          elsif current && line[/\A\s*/].length > indent
            current[1] = number
          else
            break
          end
        end
        raise Error, "#{path} review.local_review_agents holds #{items.size} block items for " \
                     "#{count} entries; migrate it by hand, see #{MIGRATION_GUIDE}" unless items.size == count

        items
      end

      def patch_agent_item!(lines, (first, last), rewrite, path)
        family, provider = find_entry_keys(lines, first, last, rewrite, path)
        head, other = [family, provider].sort
        lines[head] = entry_head(lines[head], rewrite)
        lines[other] = nil
      end

      # The surviving head line keeps the list marker, indentation, trailing
      # comment, and line ending; only `provider` or `model_family` becomes `cli`.
      def entry_head(line, rewrite)
        "#{head_prefix(line)}cli: #{rewrite[:entry]['cli']}#{trailing_comment(line)}#{line_ending(line)}"
      end

      def line_ending(line) = line[/\r?\n\z/] || "\n"

      def find_entry_keys(lines, first, last, rewrite, path)
        family = nil
        provider = nil
        (first..last).each do |number|
          line = lines[number]
          next if line.nil? || line.strip.empty? || line.lstrip.start_with?('#')
          if line.include?('{') || line.include?('}')
            raise Error, "#{rewrite[:label]} is not a block mapping in #{path}; migrate it by hand, see " \
                         "#{MIGRATION_GUIDE}"
          end

          family = number if line.match?(/\A\s*(?:-\s+)?model_family\s*:/)
          provider = number if line.match?(/\A\s*(?:-\s+)?provider\s*:/)
        end
        unless family && provider
          raise Error, "#{rewrite[:label]} lacks a plain `provider` and `model_family` line in #{path}; " \
                       "migrate it by hand, see #{MIGRATION_GUIDE}"
        end

        [family, provider]
      end

      # The surviving head line keeps the list marker and indentation, with any trailing comment.
      def head_prefix(line) = line[/\A\s*(?:-\s+)?/]

      def trailing_comment(line)
        comment = line[/\s+#.*\z/]
        comment ? " #{comment.strip}" : ''
      end

      def verify_patch!(path, patched, rewrites)
        data = YAML.safe_load(patched)
        agents = data.is_a?(Hash) && data['review'].is_a?(Hash) && data['review']['local_review_agents']
        ok = data.is_a?(Hash) && data['version'] == 2 && agents.is_a?(Array) &&
             agents.size == rewrites.size && agents.each_with_index.all? do |entry, index|
               entry.is_a?(Hash) && entry['cli'] == rewrites[index][:entry]['cli'] &&
                 (entry.keys & %w[provider model_family]).empty? &&
                 entry.reject { |key, _| key == 'cli' } ==
                   rewrites[index][:entry].reject { |key, _| key == 'cli' }
             end
        return if ok

        raise Error, "#{path} rewrite does not map one-to-one onto the planned entries; nothing was " \
                     "written, migrate it by hand, see #{MIGRATION_GUIDE}"
      rescue Psych::Exception => e
        raise Error, "#{path} rewrite is not valid YAML (#{e.message.lines.first.strip}); nothing was written"
      end

      def plan_report(path, plan)
        { 'contract' => path.delete_prefix("#{root}/"), 'version' => { 'from' => 1, 'to' => 2 },
          'reviewers' => plan[:rewrites].map { |rewrite| { 'from' => rewrite[:from], 'to' => rewrite[:entry] } },
          'apply' => 'run with --apply to write the rewrite' }
      end

      def apply_upgrade(path, plan)
        mode = File.stat(path).mode & 0o777
        original = File.read(path, encoding: 'UTF-8')
        File.write(path, plan[:patched])
        File.chmod(mode, path)
        verify_upgraded_candidate
        CheckReport.emit(plan_report(path, plan).merge('apply' => 'written'))
      rescue Shaka::Error
        File.write(path, original)
        File.chmod(mode, path)
        raise
      rescue SystemCallError => e
        raise Error, "#{path} could not be written: #{e.message}"
      end

      def verify_upgraded_candidate
        output, error, status = Open3.capture3(*ExecutableFile.helper_command(shaka_command),
                                               'seam', 'check', '--root', root, '--local')
        return if status.success?

        detail = error.strip.empty? ? output.strip : error.strip
        raise Error, "upgraded seam check failed: #{detail}"
      end

      def shaka_command = File.expand_path('../../../scripts/shaka', __dir__)
    end
  end
end
