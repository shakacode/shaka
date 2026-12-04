# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require_relative 'locations'
require_relative 'schedule_jobs'

module Shaka
  module Install
    # Turns a daily `install --update --if-idle` on or off with the user's own scheduler: a launchd
    # agent on macOS or a systemd user timer on Linux. It writes and removes only its own job, so a job
    # made by hand from the update guide under another name stays untouched.
    class Schedule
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
        @runner = runner || ->(command) { Open3.capture2e(*command).then { |out, status| [out, status.success?] } }
        job = JOBS[platform]
        raise ArgumentError, unsupported unless job

        @job = job.new(home)
      end

      def apply(choice)
        raise ArgumentError, "--schedule takes #{CHOICES.join(' or ')}" unless CHOICES.include?(choice)

        choice == 'off' ? stop : start
      end

      private

      def start
        log = File.join(@home, LOG)
        FileUtils.mkdir_p(File.dirname(log), mode: 0o700)
        @job.files([installed_helper, 'install', '--update', '--if-idle', '--directory', @directory], kept, log)
            .each { |path, text| write(path, text) }
        # Unloading first makes a repeated --schedule daily load the rewritten job; it fails harmlessly when none ran.
        @job.stop.each { |command| @runner.call(command) }
        run_all(@job.start)
        puts "Scheduled a daily Shaka update in #{@job.location}. It skips a run when Shaka was used in the last " \
             "hour and logs to #{log}. Turn it off with install --schedule off."
      end

      def installed_helper
        helper = File.join(@directory, 'skills/shaka/scripts/shaka')
        return helper if File.exist?(File.join(@directory, '.git', Locations::RECORD)) && File.executable?(helper)

        raise ArgumentError, "No Shaka installation at #{@directory}; install Shaka before scheduling updates"
      end

      def stop
        present = @job.paths.select { |path| File.exist?(path) }
        return puts 'No scheduled Shaka update to turn off.' if present.empty?

        @job.stop.each { |command| @runner.call(command) }
        FileUtils.rm_f(present)
        run_all(@job.after_stop)
        puts "Turned off the scheduled Shaka update and removed #{present.join(', ')}."
      end

      def kept = KEPT.to_h { |name| [name, @env[name]] }.reject { |_, value| value.to_s.empty? }

      def run_all(commands)
        commands.each do |command|
          output, success = @runner.call(command)
          raise ArgumentError, "#{command.join(' ')} failed: #{output.strip}" unless success
        end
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
