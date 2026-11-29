# frozen_string_literal: true

require 'json'
require_relative 'locations'
require_relative 'settings_location'

module Shaka
  module Install
    # Identifies and inspects a native Antigravity plugin installation under ~/.gemini/config/plugins/shaka.
    module AntigravityPlugin
      NAME = 'shaka'
      PLUGINS_RELATIVE = '.gemini/config/plugins'
      RELATIVE = '.gemini/config/plugins/shaka'
      CONFIG_RELATIVE = '.gemini/config/config.json'
      HOOK_GROUP = 'shaka-update-check'
      HOOK_COMMAND = './skills/shaka/scripts/shaka update-check --session-start'
      UPDATE_HINT = 'agy plugin update shaka'
      REINSTALL_HINT = 'agy plugin uninstall shaka && agy plugin install https://github.com/shakacode/shaka'
      VERSION_PATTERN = /\A[A-Za-z0-9][A-Za-z0-9._+-]*\z/
      CHAIN = ['.gemini', '.gemini/config', PLUGINS_RELATIVE, RELATIVE].freeze

      module_function

      def plugins_dir(home: Dir.home) = File.join(home, PLUGINS_RELATIVE)
      def path(home: Dir.home) = File.join(home, RELATIVE)
      def config_path(home: Dir.home) = File.join(home, CONFIG_RELATIVE)

      def inside_plugins_dir?(candidate, home: Dir.home)
        target = plugins_dir(home:)
        [File.expand_path(candidate), SettingsLocation.resolved(candidate)].any? do |item|
          [target, SettingsLocation.resolved(target)].any? { |root| item == root || item.start_with?("#{root}/") }
        end
      end

      def canonical_path?(candidate, home: Dir.home)
        target = path(home:)
        [File.expand_path(candidate), SettingsLocation.resolved(candidate)]
          .intersect?([target, SettingsLocation.resolved(target)])
      end

      def unlinked_chain?(home: Dir.home)
        CHAIN.all? { |relative| directory_without_symlink?(File.join(home, relative)) }
      end

      def canonical_root?(root, home: Dir.home)
        unlinked_chain?(home:) && File.realpath(root) == File.realpath(path(home:))
      rescue SystemCallError
        false
      end

      def present?(home: Dir.home)
        target = path(home:)
        File.exist?(target) || File.symlink?(target)
      end

      def read_manifest(root)
        manifest_path = File.join(root, 'plugin.json')
        raise ArgumentError, "plugin.json is a symbolic link: #{manifest_path}" if File.symlink?(manifest_path)
        raise ArgumentError, "Missing plugin manifest: #{manifest_path}" unless File.file?(manifest_path)

        parse_manifest(File.read(manifest_path, encoding: 'UTF-8'))
      rescue JSON::ParserError => e
        raise ArgumentError, "plugin.json is not valid JSON: #{first_line(e.message)}"
      end

      def parse_manifest(text)
        data = JSON.parse(text)
        raise ArgumentError, 'plugin.json must be a JSON object' unless data.is_a?(Hash)
        raise ArgumentError, "plugin.json name must be #{NAME}" unless data['name'] == NAME
        unless data['version'].is_a?(String) && data['version'].match?(VERSION_PATTERN)
          raise ArgumentError, 'plugin.json version is missing or invalid'
        end

        data
      end

      def config_state(home: Dir.home)
        file = config_path(home:)
        return { 'enabled' => true, 'error' => nil } unless File.exist?(file) || File.symlink?(file)

        parse_config(JSON.parse(File.read(file, encoding: 'UTF-8')))
      rescue JSON::ParserError, SystemCallError, ArgumentError => e
        { 'enabled' => nil, 'error' => "Antigravity plugin config could not be read: #{first_line(e.message)}" }
      end

      def parse_config(data)
        raise ArgumentError, 'config.json must be a JSON object' unless data.is_a?(Hash)

        plugins = data['plugins']
        return { 'enabled' => true, 'error' => nil } if plugins.nil?
        raise ArgumentError, 'config.json plugins must be a JSON object' unless plugins.is_a?(Hash)

        parse_plugin_entry(plugins[NAME])
      end

      def parse_plugin_entry(entry)
        return { 'enabled' => true, 'error' => nil } if entry.nil?
        raise ArgumentError, "config.json plugins.#{NAME} must be a JSON object" unless entry.is_a?(Hash)

        enabled = entry.key?('enabled') ? entry['enabled'] : true
        unless [true, false].include?(enabled)
          raise ArgumentError, "config.json plugins.#{NAME}.enabled must be boolean"
        end

        { 'enabled' => enabled, 'error' => nil }
      end

      def coexistence_note(home: Dir.home)
        return unless present?(home:)

        state = config_state(home:)
        return unknown_coexistence(state['error']) if state['error']
        return enabled_coexistence if state['enabled']

        "Note: native Antigravity plugin is installed at ~/#{RELATIVE} (disabled). " \
          'Run `agy plugin uninstall shaka` if you no longer need it.'
      end

      def enabled_coexistence
        "Note: native Antigravity plugin is also enabled at ~/#{RELATIVE}, so Antigravity loads Shaka twice. " \
          'Run `agy plugin disable shaka` or `agy plugin uninstall shaka` to keep one installation.'
      end

      def unknown_coexistence(error)
        "Note: native Antigravity plugin is installed at ~/#{RELATIVE}, and its enabled state could not be read " \
          "(#{error}). Fix ~/#{CONFIG_RELATIVE} or run `agy plugin disable shaka`."
      end

      def directory_without_symlink?(target) = !File.symlink?(target) && File.directory?(target)
      def first_line(text) = text.to_s.lines.first.to_s.strip

      private_class_method :parse_manifest, :parse_config, :parse_plugin_entry, :enabled_coexistence,
                           :unknown_coexistence, :directory_without_symlink?, :first_line
    end
  end
end
