# frozen_string_literal: true

module Shaka
  module Install
    # The scheduler files and commands for each supported platform, filled from skills/shaka/config templates.
    # Names differ from the update guide's hand-made examples, so turning this job off never removes one of those.
    # Each job's state query reports whether the scheduler has the job and which file it came from, so Shaka acts
    # only on a job loaded from its own file. A query that fails for any other reason is an error, never absence.
    module ScheduleJobs
      HOUR = 4
      MARKER = 'Managed by shaka install --schedule'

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

        def name = LABEL
        def location = @plist
        def paths = [@plist]

        def files(command, environment, log)
          arguments = command.map { |word| "    <string>#{xml(word)}</string>" }.join("\n")
          environment = environment.map { |key, value| "    <key>#{key}</key><string>#{xml(value)}</string>" }
          text = ScheduleJobs.render('schedule-launchd.plist', label: LABEL, hour: HOUR.to_s, log: xml(log),
                                                               arguments:, environment: environment.join("\n"))
          { @plist => text }
        end

        def start = [['launchctl', 'bootstrap', domain, @plist]]
        def stop = [['launchctl', 'bootout', "#{domain}/#{LABEL}"]]
        def after_stop = []
        def query = ['launchctl', 'print', "#{domain}/#{LABEL}"]

        def state(output, success)
          return { loaded: false } if !success && output.include?('Could not find service')
          raise ArgumentError, "#{query.join(' ')} failed: #{output.strip}" unless success

          { loaded: true, path: output[/^\s*path = (.+)$/, 1]&.strip }
        end

        private

        def domain = "gui/#{Process.uid}"
        def xml(text) = text.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
      end

      # A systemd user timer; Persistent=true catches up on a run missed while the machine was off.
      class Systemd
        NAME = 'shaka-update'
        # systemd expands $ and % and reads escapes inside quotes, so values holding these are refused, not escaped.
        UNSAFE = /[$%"\\[:cntrl:]]/
        RUNNING = %w[active activating reloading deactivating].freeze

        # The user manager reads units from $XDG_CONFIG_HOME/systemd/user when that is an absolute path.
        def initialize(home, env = {})
          config = env['XDG_CONFIG_HOME'].to_s
          config = File.join(home, '.config') unless File.absolute_path?(config)
          @directory = File.join(config, 'systemd/user')
        end

        def name = "#{NAME}.timer"
        def location = timer
        def paths = [service, timer]

        def files(command, environment, log)
          refuse_unsafe([*command, log, *environment.values])
          environment = environment.map { |key, value| "Environment=\"#{key}=#{value}\"" }.join("\n")
          words = command.map { |word| "\"#{word}\"" }.join(' ')
          service_text = ScheduleJobs.render('schedule-systemd.service', log:, environment:, command: words)
          { service => service_text,
            timer => ScheduleJobs.render('schedule-systemd.timer', hour: format('%02d', HOUR)) }
        end

        def start = [%w[systemctl --user daemon-reload], %W[systemctl --user enable --now #{name}]]
        def stop = [%W[systemctl --user disable --now #{name}]]
        def after_stop = [%w[systemctl --user daemon-reload]]
        def query = %W[systemctl --user show --property=ActiveState,UnitFileState,FragmentPath #{name}]

        # A timer counts while it runs or is enabled, so a disabled timer that is still active is not missed.
        def state(output, success)
          raise ArgumentError, "#{query.join(' ')} failed: #{output.strip}" unless success

          values = output.lines.to_h { |line| line.chomp.split('=', 2) }
          { loaded: running?(values), path: (values['FragmentPath'] unless values['FragmentPath'].to_s.empty?) }
        end

        private

        def running?(values)
          RUNNING.include?(values['ActiveState']) || values['UnitFileState'].to_s.start_with?('enabled')
        end

        def service = File.join(@directory, "#{NAME}.service")
        def timer = File.join(@directory, "#{NAME}.timer")

        def refuse_unsafe(values)
          odd = values.find { |value| value.match?(UNSAFE) }
          raise ArgumentError, unsafe(odd) if odd
        end

        def unsafe(value)
          "systemd would change #{value.inspect}, which contains $, %, a quote, a backslash, or a control " \
            'character; schedule the update by hand with https://shaka.shakacode.com/docs/keep-shaka-up-to-date'
        end
      end
    end
  end
end
