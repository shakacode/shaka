# frozen_string_literal: true

module Shaka
  class Doctor
    # The companion-skills report's wording. The including check supplies `@home` and `@unread`.
    module CompanionSkillsText
      private

      def report(count, broken, duplicates)
        duplicate_lines = duplicates.filter_map { |agent, found| duplicate_text(agent, found) }
        problems = [*duplicate_lines, broken_text(broken), *@unread.uniq].compact
        if problems.empty?
          return check(self.class::NAME, 'healthy', "no duplicate names or broken links in #{count} skill folder(s)")
        end

        check(self.class::NAME, 'degraded', problems.join('; '), guidance: guidance(duplicate_lines.any?, broken))
      end

      def duplicate_text(agent, duplicates)
        return if duplicates.empty?

        items = duplicates.sort.map { |name, where| "#{name} (#{where.join(', ')})" }
        "#{agent} loads #{duplicates.length} skill name(s) twice: #{items.join(', ')}"
      end

      def broken_text(broken)
        return if broken.empty?

        "#{broken.length} skill link(s) point nowhere: #{broken.map { |path| shown(path) }.join(', ')}"
      end

      def guidance(has_duplicates, broken)
        steps = []
        steps << 'Keep one copy of each duplicated skill, or disable the plugin that repeats it.' if has_duplicates
        steps << 'Repoint or remove each broken link.' if broken.any?
        steps << 'Fix access to each path reported as not read, and repair any invalid plugin record.' if @unread.any?
        "#{steps.join(' ')} Doctor changes nothing."
      end

      def shown(path) = path.start_with?("#{@home}/") ? "~#{path.delete_prefix(@home)}" : path
    end
  end
end
