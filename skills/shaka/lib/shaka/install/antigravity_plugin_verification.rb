# frozen_string_literal: true

require 'json'
require 'open3'
require 'rbconfig'
require_relative '../executable_file'
require_relative 'antigravity_plugin'
require_relative 'directory_safety'

module Shaka
  module Install
    # Verifies a native Antigravity plugin installation's path safety, manifest, hooks, config, and startup.
    class AntigravityPluginVerification
      include DirectorySafety

      REQUIRED_DIRS = %w[skills skills/shaka skills/shaka/scripts skills/shaka/lib skills/shaka/lib/shaka].freeze
      REQUIRED_FILES = %w[plugin.json hooks.json skills/shaka/SKILL.md skills/shaka/scripts/shaka
                          skills/shaka/scripts/shaka.rb].freeze
      SAFE_TREES = %w[skills/shaka/scripts skills/shaka/lib].freeze
      DOT_ENTRY = %r{(?:\A|/)\.{1,2}\z}

      def self.verify!(root, home: Dir.home, run_smoke: false) = new(root, home:).verify!(run_smoke:)

      def self.inspect(home: Dir.home) = AntigravityPluginInspection.inspect(home:)

      def initialize(root, home: Dir.home)
        @root = root
        @home = home
      end

      def verify!(run_smoke: false)
        verify_location!
        verify_safe_directory(@root, 'Antigravity plugin')
        verify_required_entries!
        verify_tree_safety!
        manifest = AntigravityPlugin.read_manifest(@root)
        verify_hooks!
        verify_config!
        verify_smoke! if run_smoke
        manifest
      end

      private

      def verify_location!
        return if AntigravityPlugin.canonical_root?(@root, home: @home)

        raise ArgumentError,
              "Antigravity plugin must be a non-symlinked directory at #{AntigravityPlugin.path(home: @home)}"
      end

      def verify_required_entries!
        REQUIRED_DIRS.each { |rel| require_entry!(rel, :dir) }
        REQUIRED_FILES.each { |rel| require_entry!(rel, :file) }
        helper = File.join(@root, 'skills/shaka/scripts/shaka')
        return if ExecutableFile.mode_bit_or_shebang?(helper)

        raise ArgumentError, "Plugin helper is not executable: #{helper}"
      end

      def require_entry!(rel, kind)
        full = File.join(@root, rel)
        raise ArgumentError, "Antigravity plugin #{rel} is a symbolic link: #{full}" if File.symlink?(full)
        return if kind == :dir ? File.directory?(full) : File.file?(full)

        raise ArgumentError, "Missing Antigravity plugin #{kind == :dir ? 'directory' : 'file'}: #{rel}"
      end

      def verify_tree_safety!
        (%w[skills skills/shaka] + REQUIRED_FILES).each { |rel| check_entry_safety!(File.join(@root, rel)) }
        SAFE_TREES.each { |tree| check_tree_safety!(File.join(@root, tree)) }
      end

      def check_tree_safety!(base)
        check_entry_safety!(base)
        Dir.glob('**/*', File::FNM_DOTMATCH, base:).grep_v(DOT_ENTRY).sort.each do |rel|
          check_entry_safety!(File.join(base, rel))
        end
      end

      def check_entry_safety!(full)
        entry = File.lstat(full)
        raise ArgumentError, "Antigravity plugin contains a symbolic link: #{full}" if entry.symlink?
        raise ArgumentError, "Antigravity plugin entry is not a regular file or directory: #{full}" unless
          entry.file? || entry.directory?

        verify_entry_owner_and_mode!(full, entry)
      end

      def verify_entry_owner_and_mode!(full, entry)
        unless trusted_owner?(entry)
          reason = owner_reason(entry.uid, hidden: hidden_owner?(entry.uid))
          raise ArgumentError, "Antigravity plugin is unsafe: #{full} #{reason}"
        end
        return unless entry.mode.anybits?(0o022)

        refuse_unsafe("Antigravity plugin is unsafe: #{full} #{DirectorySafety::WRITABLE}",
                      DirectorySafety::WRITABLE, full, entry)
      end

      def verify_hooks!
        data = parse_json(File.join(@root, 'hooks.json'), 'hooks.json')
        group = data[AntigravityPlugin::HOOK_GROUP] if data.is_a?(Hash)
        entries = group['SessionStart'] if group.is_a?(Hash)
        expected = { 'type' => 'command', 'command' => AntigravityPlugin::HOOK_COMMAND }
        return if entries.is_a?(Array) && entries.include?(expected)

        raise ArgumentError, "hooks.json must define #{AntigravityPlugin::HOOK_GROUP}.SessionStart command"
      end

      def verify_config!
        state = AntigravityPlugin.config_state(home: @home)
        raise ArgumentError, state['error'] if state['error']
      end

      def verify_smoke!
        output, status = run_smoke_helper
        raise ArgumentError, "Antigravity plugin helper failed to start: #{first_line(output)}" unless status.success?

        parsed = JSON.parse(output)
        return if parsed.is_a?(Hash) && parsed.dig('source', 'kind') == 'antigravity_plugin'

        raise ArgumentError, 'Antigravity plugin helper did not report antigravity_plugin identity'
      rescue JSON::ParserError => e
        raise ArgumentError, "Antigravity plugin helper output was not valid JSON: #{first_line(e.message)}"
      end

      def run_smoke_helper
        env = { 'HOME' => @home, 'SHAKA_RUBY' => RbConfig.ruby, 'SHAKA_NOTICES' => 'off' }
        helper = File.join(@root, 'skills/shaka/scripts/shaka')
        Open3.capture2e(env, helper, 'doctor', '--installation-json', chdir: @root)
      end

      def parse_json(path, label)
        JSON.parse(File.read(path, encoding: 'UTF-8'))
      rescue JSON::ParserError => e
        raise ArgumentError, "#{label} is not valid JSON: #{first_line(e.message)}"
      end

      def first_line(text) = text.to_s.lines.first.to_s.strip
    end

    # Summarizes an Antigravity plugin's offline status for install --status without raising.
    module AntigravityPluginInspection
      module_function

      def inspect(home: Dir.home)
        return unless AntigravityPlugin.present?(home:)

        root = AntigravityPlugin.path(home:)
        state = AntigravityPlugin.config_state(home:)
        status = check(root, home:)
        { 'path' => resolved_or_self(root), 'version' => read_version(root), 'enabled' => state['enabled'],
          'config_error' => state['error'], 'error' => status[:error], 'unsafe' => status[:unsafe],
          'unsafe_step' => status[:unsafe_step] }
      end

      def check(root, home: Dir.home)
        AntigravityPluginVerification.verify!(root, home:, run_smoke: false)
        { error: nil, unsafe: false, unsafe_step: nil }
      rescue DirectorySafety::Unsafe => e
        { error: e.detail, unsafe: true, unsafe_step: e.step }
      rescue ArgumentError, SystemCallError => e
        unsafe = e.message.include?('is unsafe:') || e.message.include?('unsafe parent:')
        { error: e.message, unsafe:, unsafe_step: nil }
      end

      def read_version(root)
        AntigravityPlugin.read_manifest(root)['version']
      rescue ArgumentError, SystemCallError
        nil
      end

      def resolved_or_self(path)
        File.realpath(path)
      rescue SystemCallError
        path
      end
    end
  end
end
