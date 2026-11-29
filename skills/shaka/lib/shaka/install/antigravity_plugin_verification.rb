# frozen_string_literal: true

require 'json'
require_relative '../executable_file'
require_relative 'antigravity_plugin'
require_relative 'directory_safety'

module Shaka
  module Install
    # Walks line-leading literal require_relative edges statically (matching Shaka's convention) so
    # missing transitive Ruby files are caught offline without executing plugin code.
    module AntigravityPluginRequires
      REQUIRE_RELATIVE = /\A\s*require_relative\s+(['"])([^'"]+)\1/

      private

      def verify_requires!
        real_root = File.realpath(@root)
        queue = [File.join(real_root, 'skills/shaka/scripts/shaka.rb')]
        seen = {}
        while (file = queue.shift)
          next if seen[file]

          seen[file] = true
          walk_requires(file, real_root, queue)
        end
      end

      def walk_requires(file, real_root, queue)
        File.foreach(file, encoding: 'UTF-8') do |line|
          rel = line[REQUIRE_RELATIVE, 2]
          queue << resolve_require!(file, rel, real_root) if rel
        end
      end

      def resolve_require!(file, rel, real_root)
        candidate = File.expand_path(rel.end_with?('.rb') ? rel : "#{rel}.rb", File.dirname(file))
        raise ArgumentError, "Antigravity plugin require escapes plugin root: #{rel}" unless
          candidate.start_with?("#{real_root}/")
        raise ArgumentError, "Missing Antigravity plugin Ruby file: #{candidate.delete_prefix("#{real_root}/")}" unless
          File.file?(candidate) && !File.symlink?(candidate)

        real_candidate = File.realpath(candidate)
        unless real_candidate.start_with?("#{real_root}/")
          raise ArgumentError, "Antigravity plugin require escapes plugin root: #{rel}"
        end

        real_candidate
      end
    end

    # Verifies a native Antigravity plugin installation's path safety, manifest, hooks, config, and requires
    # without executing code inside the plugin.
    class AntigravityPluginVerification
      include AntigravityPluginRequires
      include DirectorySafety

      # Typed error for unsafe ownership/mode checks that cannot be cleared with chmod go-w.
      class UnsafeEntry < ArgumentError; end

      REQUIRED_DIRS = %w[skills skills/shaka skills/shaka/config skills/shaka/scripts skills/shaka/lib
                         skills/shaka/lib/shaka].freeze
      REQUIRED_FILES = %w[plugin.json hooks.json skills/shaka/SKILL.md skills/shaka/scripts/shaka
                          skills/shaka/scripts/shaka.rb skills/shaka/config/defaults.yml
                          skills/shaka/config/opening-prompt.md skills/shaka/config/workflow.yml].freeze
      SAFE_TREES = %w[skills/shaka/config skills/shaka/scripts skills/shaka/lib].freeze
      DOT_ENTRY = %r{(?:\A|/)\.{1,2}\z}
      EXPECTED_HOOKS = {
        AntigravityPlugin::HOOK_GROUP => {
          'SessionStart' => [{ 'type' => 'command', 'command' => AntigravityPlugin::HOOK_COMMAND }]
        }
      }.freeze

      def self.verify!(root, home: Dir.home) = new(root, home:).verify!
      def self.summary(home: Dir.home) = AntigravityPluginInspection.summary(home:)

      def initialize(root, home: Dir.home)
        @root = root
        @home = home
      end

      def verify!
        verify_location!
        verify_safe_directory_typed!(@root)
        verify_required_entries!
        verify_tree_safety!
        manifest = AntigravityPlugin.read_manifest(@root)
        verify_hooks!
        verify_config!(manifest)
        verify_requires!
        manifest
      end

      private

      def verify_location!
        return if AntigravityPlugin.canonical_root?(@root, home: @home)

        raise ArgumentError,
              "Antigravity plugin must be a non-symlinked directory at #{AntigravityPlugin.path(home: @home)}"
      end

      def verify_safe_directory_typed!(path)
        verify_safe_directory(path, 'Antigravity plugin')
      rescue DirectorySafety::Unsafe
        raise
      rescue ArgumentError => e
        raise UnsafeEntry, e.message
      end

      def verify_required_entries!
        REQUIRED_DIRS.each { |rel| require_entry!(rel, :dir) }
        REQUIRED_FILES.each { |rel| require_entry!(rel, :file) }
        helper = File.join(@root, 'skills/shaka/scripts/shaka')
        raise ArgumentError, "Plugin helper is not executable: #{helper}" unless ExecutableFile.executable?(helper)
      end

      def require_entry!(rel, kind)
        full = File.join(@root, rel)
        raise ArgumentError, "Antigravity plugin #{rel} is a symbolic link: #{full}" if File.symlink?(full)
        return if kind == :dir ? File.directory?(full) : File.file?(full)

        raise ArgumentError, "Missing Antigravity plugin #{kind == :dir ? 'directory' : 'file'}: #{rel}"
      end

      def verify_tree_safety!
        (%w[skills skills/shaka] + REQUIRED_FILES).each { |rel| check_entry_safety!(File.join(@root, rel)) }
        SAFE_TREES.each do |tree|
          base = File.join(@root, tree)
          check_entry_safety!(base)
          Dir.glob('**/*', File::FNM_DOTMATCH, base:).grep_v(DOT_ENTRY).sort
             .each { |rel| check_entry_safety!(File.join(base, rel)) }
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
          raise UnsafeEntry,
                "Antigravity plugin is unsafe: #{full} #{owner_reason(entry.uid, hidden: hidden_owner?(entry.uid))}"
        end
        return unless entry.mode.anybits?(0o022)

        refuse_unsafe("Antigravity plugin is unsafe: #{full} #{DirectorySafety::WRITABLE}",
                      DirectorySafety::WRITABLE, full, entry)
      rescue ArgumentError => e
        raise e.is_a?(DirectorySafety::Unsafe) ? e : UnsafeEntry.new(e.message)
      end

      def verify_hooks!
        data = JSON.parse(File.read(File.join(@root, 'hooks.json'), encoding: 'UTF-8'))
        return if data == EXPECTED_HOOKS

        raise ArgumentError, "hooks.json must define only #{AntigravityPlugin::HOOK_GROUP}.SessionStart command"
      rescue JSON::ParserError => e
        raise ArgumentError, "hooks.json is not valid JSON: #{e.message.lines.first.to_s.strip}"
      end

      def verify_config!(manifest)
        state = AntigravityPlugin.config_state(home: @home, manifest:)
        raise ArgumentError, state['error'] if state['error']
      end
    end

    # Summarizes an Antigravity plugin's offline status for install --status without raising.
    module AntigravityPluginInspection
      module_function

      def summary(home: Dir.home)
        return unless AntigravityPlugin.present?(home:)

        root = AntigravityPlugin.path(home:)
        manifest = read_manifest(root)
        state = AntigravityPlugin.config_state(home:, manifest:)
        status = check(root, home:)
        { 'path' => resolved_or_self(root), 'version' => manifest&.fetch('version', nil),
          'enabled' => state['enabled'], 'config_error' => state['error'],
          'error' => status[:error], 'unsafe' => status[:unsafe], 'unsafe_step' => status[:unsafe_step] }
      end

      def check(root, home: Dir.home)
        AntigravityPluginVerification.verify!(root, home:)
        { error: nil, unsafe: false, unsafe_step: nil }
      rescue DirectorySafety::Unsafe => e
        { error: e.detail, unsafe: true, unsafe_step: e.step }
      rescue AntigravityPluginVerification::UnsafeEntry => e
        { error: e.message, unsafe: true, unsafe_step: nil }
      rescue ArgumentError, SystemCallError => e
        { error: e.message, unsafe: false, unsafe_step: nil }
      end

      def read_manifest(root)
        AntigravityPlugin.read_manifest(root)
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
