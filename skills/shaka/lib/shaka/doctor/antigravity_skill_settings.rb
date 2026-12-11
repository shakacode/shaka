# frozen_string_literal: true

require 'json'

module Shaka
  class Doctor
    # Skill names ~/.gemini/config/skills.json tells Antigravity to skip in one skills folder.
    module AntigravitySkillSettings
      ANTIGRAVITY_SKILL_SETTINGS = File.join('.gemini', 'config', 'skills.json')

      private

      # A name is skipped only when every entry for the folder excludes it.
      # A file that cannot be read skips nothing, so a real duplicate is never hidden.
      def antigravity_excluded_skills(folder)
        target = resolved_existing(folder)
        lists = antigravity_skill_entries.filter_map { |entry| entry_exclusions(entry, target) }
        lists.empty? ? [] : lists.reduce(:&)
      rescue JSON::ParserError, SystemCallError, TypeError, ArgumentError => e
        @unread << "Antigravity skill settings not read: #{first_line(e.message)}"
        []
      end

      def antigravity_skill_entries
        raw = read_json(File.join(@home, ANTIGRAVITY_SKILL_SETTINGS), reject_dangling: true)
        check_utf8(raw)
        entries = object(raw, ANTIGRAVITY_SKILL_SETTINGS).fetch('entries', [])
        raise TypeError, 'entries is not a list of objects' unless entries.is_a?(Array) && entries.all?(Hash)

        entries
      end

      def check_utf8(value)
        return raise ArgumentError, 'invalid UTF-8 in skills.json' if value.is_a?(String) && !value.valid_encoding?

        value.each { |item| check_utf8(item) } if value.is_a?(Enumerable)
      end

      def entry_exclusions(entry, target)
        path = entry['path']
        raise TypeError, 'entries path is not a string' unless path.is_a?(String)
        raise ArgumentError, 'string contains null byte' if path.include?("\0")

        exclude = entry.fetch('exclude', [])
        raise TypeError, 'entries exclude is not a list of strings' unless exclude.is_a?(Array) && exclude.all?(String)
        return unless target

        exclude if resolved_existing(settings_path(path)) == target
      end

      # `~` means this home and a relative path starts at ~/.gemini/config. Resolve symlinks
      # physically so a symlink-plus-`..` path cannot lexically collapse onto ~/.agents/skills.
      def settings_path(path)
        return File.join(@home, path.delete_prefix('~')) if path == '~' || path.start_with?('~/')
        return path if File.absolute_path?(path)

        File.join(@home, File.dirname(ANTIGRAVITY_SKILL_SETTINGS), path)
      end

      def resolved_existing(path)
        File.realpath(path)
      rescue SystemCallError
        nil
      end

      def utf8_json(bytes)
        text = bytes.force_encoding(Encoding::UTF_8)
        text.valid_encoding? ? text : raise(JSON::ParserError)
      end
    end
  end
end
