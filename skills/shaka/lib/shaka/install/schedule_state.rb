# frozen_string_literal: true

module Shaka
  module Install
    # Asks the scheduler about the job and runs its commands, so on and off follow what the scheduler has loaded
    # rather than which files happen to exist.
    module ScheduleState
      PAUSE = 2

      private

      # A job that stays loaded keeps its files, so off can be retried.
      def unload
        failures = @job.stop.filter_map do |command|
          output, success = @runner.call(command)
          "#{command.join(' ')} failed: #{output.strip}" unless success
        end
        return unless loaded?

        raise ArgumentError, (failures.empty? ? 'The scheduled Shaka update is still loaded' : failures.join('; '))
      end

      def loaded? = @runner.call(@job.loaded).last

      def refuse_foreign
        foreign = @job.paths.select { |path| File.exist?(path) && !File.read(path).include?(ScheduleJobs::MARKER) }
        return if foreign.empty?

        raise ArgumentError, "#{foreign.join(', ')} was not written by install --schedule; move it aside first"
      end

      def refuse_unknown_loaded_job
        return if @job.paths.any? { |path| File.exist?(path) } || !loaded?

        raise ArgumentError, "A scheduled job named #{@job.name} is loaded from a file Shaka did not write here; " \
                             'run install --schedule off first'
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

      def run(command)
        Open3.capture2e(*command).then { |output, status| [output, status.success?] }
      rescue SystemCallError => e
        [e.message, false]
      end
    end
  end
end
