# frozen_string_literal: true

require 'json'
require_relative 'antigravity_plugin'
require_relative 'locations'
require_relative 'status_inventory'
require_relative 'status_links'
require_relative 'status_healthy'
require_relative 'status_unsupported'
require_relative 'status_text'

module Shaka
  module Install
    # The install command's --status and --json flags.
    module StatusFlags
      private

      def status_options(options)
        options.on('--status', 'Name the installation state and one next step; changes nothing') { @actions << :status }
        options.on('--json', 'With --status, print the report as JSON') { @options[:json] = true }
      end

      def validate_status
        raise ArgumentError, '--json works only with --status' if @options[:json] && @actions != [:status]
      end

      def print_status = Status.new(source: @source, directory: @options[:directory]).print(json: @options[:json])
    end

    # Names the installation state with one next step. Read-only and offline: it never fetches,
    # creates a directory, or rewrites a record or link.
    class Status
      def initialize(source:, directory: nil, home: Dir.home)
        @inventory = StatusInventory.new(source:, directory:, home:)
        @healthy = StatusHealthy.new(@inventory)
      end

      def call
        findings = problems
        chosen = first_problem(findings) || @healthy.finding
        title, severity = StatusStates::STATES.fetch(chosen['id'])
        { 'schema_version' => 1, 'state' => chosen['id'], 'title' => title, 'severity' => severity,
          **chosen.slice('location', 'detail', 'next_command', 'decision'),
          'variants' => @healthy.variants, 'findings' => findings.map { |item| item.except('rank') },
          'inventory' => inventory }
      end

      def render(report = call) = StatusText.render(report)

      def print(json: false)
        report = call
        puts json ? JSON.pretty_generate(report) : render(report)
      end

      private

      def first_problem(findings)
        ranked = findings.group_by { |item| item['rank'] || item['id'] }
        StatusStates::PROBLEMS.lazy.filter_map { |id| ranked[id]&.first }.first
      end

      def problems
        findings = base_problems + plugin_findings + [@healthy.unregistered_helper]
        findings.compact.uniq { |item| [item['id'], item['location']] }
      end

      def base_problems
        @inventory.checkouts.values.flat_map(&:findings) + StatusLinks.new(@inventory).findings +
          StatusUnsupported.new(@inventory).findings
      end

      def plugin_findings
        plugin = @inventory.antigravity_plugin
        return [] unless plugin

        [plugin_issue(plugin)].compact
      end

      def plugin_issue(plugin)
        return unsafe_plugin(plugin) if plugin['unsafe']
        return damaged_plugin(plugin) if plugin['error']
        return disabled_plugin(plugin) if plugin['enabled'] == false && @healthy.primary.nil?

        duplicate = duplicate_antigravity_skill(plugin)
        duplicate_plugin(plugin, duplicate) if plugin['enabled'] == true && duplicate
      end

      def unsafe_plugin(plugin)
        step = plugin['unsafe_step']
        decision = 'Fix the unsafe plugin permissions.' unless step
        StatusStates.finding('B10', plugin['path'], plugin['error'], command: step, decision:)
      end

      def damaged_plugin(plugin)
        decision = if plugin['config_error'] && plugin['error'] == plugin['config_error']
                     "Fix ~/#{AntigravityPlugin::CONFIG_RELATIVE} so Antigravity can read plugin enablement."
                   else
                     "Reinstall the Antigravity plugin with `#{AntigravityPlugin::REINSTALL_HINT}`."
                   end
        StatusStates.finding('B12', plugin['path'], plugin['error'], decision:)
      end

      def disabled_plugin(plugin)
        source = if plugin['disabled_by'] == 'manifest'
                   "~/#{AntigravityPlugin::RELATIVE}/plugin.json"
                 else
                   "~/#{AntigravityPlugin::CONFIG_RELATIVE}"
                 end
        StatusStates.finding('B12', plugin['path'],
                             "Antigravity plugin is installed but disabled in #{source}",
                             command: 'agy plugin enable shaka')
      end

      def duplicate_plugin(plugin, shared)
        StatusStates.finding('B12', plugin['path'],
                             "Antigravity loads Shaka twice (native plugin and #{shared})",
                             decision: 'Run `agy plugin disable shaka` or `agy plugin uninstall shaka` to keep ' \
                                       'the checkout, or remove the duplicate skill to use only the plugin.')
      end

      def duplicate_antigravity_skill(plugin)
        skills = Package::ALLOWED.select { |name| File.file?(File.join(plugin['path'], 'skills', name, 'SKILL.md')) }
        [Locations::HOSTS.fetch('antigravity'), '.gemini/config/skills'].each do |folder|
          match = skills.find { |name| File.file?(File.join(@inventory.home, folder, name, 'SKILL.md')) }
          return File.join('~', folder, match) if match
        end
        nil
      end

      def inventory
        data = { 'checkouts' => @inventory.checkouts.values.map { |checkout| checkout_entry(checkout) },
                 'unreadable_records' => @inventory.unreadable.keys,
                 'links' => @inventory.links.map { |link| link_entry(link) },
                 'trials' => @inventory.trials }
        plugin = @inventory.antigravity_plugin
        if plugin
          data['antigravity_plugin'] = plugin.slice('path', 'version', 'enabled', 'config_error', 'error').compact
        end
        data
      end

      def link_entry(link) = link.slice('path', 'target').merge('owner' => @inventory.owner(link))

      def checkout_entry(checkout)
        { 'root' => checkout.root, 'repository' => StatusStates.redact(checkout.record['repository']),
          **checkout.record.slice('branch', 'release', 'revision'),
          'targets' => checkout.record['targets'] }
      end
    end
  end
end
