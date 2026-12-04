# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require_relative 'checkout'
require_relative 'schedule_jobs'
require_relative 'schedule_state'
require_relative 'settings_location'

module Shaka
  module Install
    # Turns a daily `install --update --if-idle` on or off with the user's own scheduler: a launchd
    # agent on macOS or a systemd user timer on Linux. It writes and removes only its own job, so a job
    # made by hand from the update guide under another name stays untouched.
    class Schedule
      include ScheduleState

      CHOICES = %w[daily off].freeze
      LOG = '.local/state/shaka/scheduled-update.log'
      JOBS = { 'darwin' => ScheduleJobs::Launchd, 'linux' => ScheduleJobs::Systemd }.freeze
      # The job starts with almost no environment, so it keeps the PATH that finds git and gh now.
      KEPT = %w[PATH SHAKA_CALL_LOG SHAKA_RUBY].freeze

      def self.platform(host_os = RbConfig::CONFIG['host_os'])
        case host_os
        when /darwin/ then 'darwin'
        when /linux/ then 'linux'
        end
      end

      # runner takes a command array and returns [output, success].
      def initialize(directory:, home: Dir.home, platform: self.class.platform, env: ENV, runner: nil)
        @directory = File.expand_path(directory)
        @home = home
        @env = env
        @runner = runner || method(:run)
        job = JOBS[platform]
        raise ArgumentError, unsupported unless job

        @job = job.new(home, env)
      end

      def apply(choice)
        raise ArgumentError, "--schedule takes #{CHOICES.join(' or ')}" unless CHOICES.include?(choice)

        choice == 'off' ? stop : start
      end

      private

      # Daily never replaces a job: changing one means off, then daily, so a failed start cannot lose a working job.
      def start
        checkout = installed_checkout
        refuse_existing(own_files, scheduler_state)
        log = File.join(@home, LOG)
        FileUtils.mkdir_p(File.dirname(log), mode: 0o700)
        activate(checkout.root, log)
        puts "Scheduled a daily Shaka update in #{@job.location}. It skips a run when Shaka was used in the last " \
             "hour and logs to #{log}. Turn it off with install --schedule off."
      end

      # A job that cannot start leaves no files behind for a scheduler that does not know them.
      def activate(root, log)
        written = write_job(root, log)
        run_all(@job.start, retry_once: true)
      rescue ArgumentError
        FileUtils.rm_f(written) if written
        raise
      end

      def write_job(root, log)
        command = [File.join(root, 'skills/shaka/scripts/shaka'), 'install', '--update', '--if-idle', '--directory',
                   root]
        @job.files(command, kept, log).each { |path, text| write(path, text) }.keys
      end

      # The same checks every installer action makes: a safe directory outside the settings folder and a record
      # that matches it, so the job never runs an update the installer would refuse.
      def installed_checkout
        checkout = Checkout.new(@directory)
        helper = File.join(checkout.root, 'skills/shaka/scripts/shaka')
        unless File.exist?(File.join(checkout.root, '.git', Checkout::RECORD)) && File.executable?(helper)
          raise ArgumentError, "No Shaka installation at #{@directory}; install Shaka before scheduling updates"
        end

        refuse_settings_folder(checkout.root)

        checkout.verify_directories
        checkout.read_record
        checkout
      end

      def refuse_settings_folder(root)
        return unless SettingsLocation.inside?(root, @home)

        raise ArgumentError, "#{root} is in Shaka's settings folder; move the installation, then schedule"
      end

      # Off stops only a job the scheduler loaded from Shaka's own file, or removes Shaka's files when none is loaded.
      def stop
        files = own_files
        state = scheduler_state
        return puts 'No scheduled Shaka update to turn off.' if files.empty? && !state[:loaded]

        refuse_unowned(state) unless owned?(files, state)
        unload if state[:loaded]
        FileUtils.rm_f(files)
        run_all(@job.after_stop)
        puts "Turned off the scheduled Shaka update and removed #{files.join(', ')}."
      end

      # The job starts in /, so a relative call-log path or PATH entry is saved absolute against this directory.
      def kept
        values = KEPT.to_h { |name| [name, @env[name]] }.reject { |_, value| value.to_s.empty? }
        log = values['SHAKA_CALL_LOG']
        values['SHAKA_CALL_LOG'] = File.expand_path(log) if log && log != 'off'
        values['PATH'] &&= absolute_path_entries(values['PATH'])
        values
      end

      def absolute_path_entries(path)
        path.split(File::PATH_SEPARATOR, -1).map { |entry| File.expand_path(entry) }.join(File::PATH_SEPARATOR)
      end

      def write(path, text)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, text, perm: 0o644)
      end

      def unsupported
        'install --schedule supports macOS and Linux; on Windows, follow the Task Scheduler steps in ' \
          'https://shaka.shakacode.com/docs/keep-shaka-up-to-date'
      end
    end
  end
end
