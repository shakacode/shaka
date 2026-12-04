# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require_relative 'checkout'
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
      PAUSE = 2
      # Every file the job writes carries this line; a file at the same path without it belongs to someone else.
      MARKER = 'Managed by shaka install --schedule'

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

      def start
        checkout = installed_checkout
        refuse_foreign
        log = File.join(@home, LOG)
        FileUtils.mkdir_p(File.dirname(log), mode: 0o700)
        write_job(checkout.root, log)
        # Unloading first makes a repeated --schedule daily load the rewritten job; it fails harmlessly when none ran.
        @job.stop.each { |command| @runner.call(command) }
        run_all(@job.start, retry_once: true)
        puts "Scheduled a daily Shaka update in #{@job.location}. It skips a run when Shaka was used in the last " \
             "hour and logs to #{log}. Turn it off with install --schedule off."
      end

      def write_job(root, log)
        command = [File.join(root, 'skills/shaka/scripts/shaka'), 'install', '--update', '--if-idle',
                   '--directory', root]
        @job.files(command, kept, log).each { |path, text| write(path, text) }
      end

      # The same checks every installer action makes: a safe directory and a record that matches it.
      def installed_checkout
        checkout = Checkout.new(@directory)
        helper = File.join(checkout.root, 'skills/shaka/scripts/shaka')
        unless File.exist?(File.join(checkout.root, '.git', Checkout::RECORD)) && File.executable?(helper)
          raise ArgumentError, "No Shaka installation at #{@directory}; install Shaka before scheduling updates"
        end

        checkout.verify_directories
        checkout.read_record
        checkout
      end

      def stop
        refuse_foreign
        present = @job.paths.select { |path| File.exist?(path) }
        return puts 'No scheduled Shaka update to turn off.' if present.empty?

        unload
        FileUtils.rm_f(present)
        run_all(@job.after_stop)
        puts "Turned off the scheduled Shaka update and removed #{present.join(', ')}."
      end

      # A stop that fails while the job stays loaded keeps the files, so off can be retried.
      def unload
        failures = @job.stop.filter_map do |command|
          output, success = @runner.call(command)
          "#{command.join(' ')} failed: #{output.strip}" unless success
        end
        raise ArgumentError, failures.join('; ') if failures.any? && @runner.call(@job.loaded).last
      end

      def refuse_foreign
        foreign = @job.paths.select { |path| File.exist?(path) && !File.read(path).include?(MARKER) }
        return if foreign.empty?

        raise ArgumentError, "#{foreign.join(', ')} was not written by install --schedule; move it aside first"
      end

      # A relative call-log path would resolve against the job's working directory, /, so it is saved absolute.
      def kept
        values = KEPT.to_h { |name| [name, @env[name]] }.reject { |_, value| value.to_s.empty? }
        log = values['SHAKA_CALL_LOG']
        values['SHAKA_CALL_LOG'] = File.expand_path(log) if log && log != 'off'
        values
      end

      # launchd can refuse a bootstrap that follows a bootout of the same job too closely, so start retries once.
      def run_all(commands, retry_once: false)
        commands.each do |command|
          output, success = @runner.call(command)
          if !success && retry_once
            sleep PAUSE
            output, success = @runner.call(command)
          end
          raise ArgumentError, "#{command.join(' ')} failed: #{output.strip}" unless success
        end
      end

      def run(command) = Open3.capture2e(*command).then { |output, status| [output, status.success?] }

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
