# frozen_string_literal: true

module Shaka
  module Install
    # The scheduler files and commands for each supported platform, filled from skills/shaka/config templates.
    # Names differ from the update guide's hand-made examples, so turning this job off never removes one of those.
    module ScheduleJobs
      HOUR = 4

      # Loaded here because the installer's own files must load without the rest of the helper.
      def self.render(name, **)
        require_relative '../packaged_text'
        PackagedText.render(name, **)
      end

      # A launchd agent; a run missed during sleep starts when the Mac wakes.
      class Launchd
        LABEL = 'com.shakacode.shaka-update'

        def initialize(home, _env = {})
          @plist = File.join(home, 'Library/LaunchAgents', "#{LABEL}.plist")
        end

        def location = @plist
        def paths = [@plist]

        def files(command, environment, log)
          arguments = command.map { |word| "    <string>#{xml(word)}</string>" }.join("\n")
          environment = environment.map do |key, value|
            "    <key>#{key}</key><string>#{xml(value)}</string>"
          end.join("\n")
          text = ScheduleJobs.render('schedule-launchd.plist', label: LABEL, hour: HOUR.to_s, log: xml(log),
                                                               arguments:, environment:)
          { @plist => text }
        end

        def start = [['launchctl', 'bootstrap', domain, @plist]]
        def stop = [['launchctl', 'bootout', "#{domain}/#{LABEL}"]]
        def loaded = ['launchctl', 'print', "#{domain}/#{LABEL}"]
        def after_stop = []

        private

        def domain = "gui/#{Process.uid}"
        def xml(text) = text.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
      end

      # A systemd user timer; Persistent=true catches up on a run missed while the machine was off.
      class Systemd
        NAME = 'shaka-update'

        # The user manager reads units from $XDG_CONFIG_HOME/systemd/user when that is an absolute path.
        def initialize(home, env = {})
          config = env['XDG_CONFIG_HOME'].to_s
          config = File.join(home, '.config') unless File.absolute_path?(config)
          @directory = File.join(config, 'systemd/user')
        end

        def location = timer
        def paths = [service, timer]

        def files(command, environment, log)
          environment = environment.map { |key, value| "Environment=#{quote("#{key}=#{value}")}" }.join("\n")
          words = command.map { |word| quote(word.gsub('$', '$$')) }.join(' ')
          service_text = ScheduleJobs.render('schedule-systemd.service', log: escape(log), environment:, command: words)
          { service => service_text,
            timer => ScheduleJobs.render('schedule-systemd.timer', hour: format('%02d', HOUR)) }
        end

        def start = [%w[systemctl --user daemon-reload], %W[systemctl --user enable --now #{NAME}.timer]]
        def stop = [%W[systemctl --user disable --now #{NAME}.timer]]
        def loaded = %W[systemctl --user is-active --quiet #{NAME}.timer]
        def after_stop = [%w[systemctl --user daemon-reload]]

        private

        def service = File.join(@directory, "#{NAME}.service")
        def timer = File.join(@directory, "#{NAME}.timer")

        # systemd expands % specifiers everywhere and reads backslash escapes inside quotes; ExecStart also
        # expands $VARIABLE, so its words double each $ first.
        def escape(text) = text.gsub('%', '%%')
        def quote(text) = "\"#{escape(text).gsub('\\', '\\\\\\\\').gsub('"', '\\"')}\""
      end
    end
  end
end
