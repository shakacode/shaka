# frozen_string_literal: true

module Shaka
  module Install
    # Asks the scheduler about the job and runs its commands. Shaka changes a job only when the scheduler loaded it
    # from Shaka's own marked file, or when nothing is loaded; anything else is refused for the user to resolve.
    module ScheduleState
      PAUSE = 2

      private

      def scheduler_state = @job.state(*@runner.call(@job.query))

      # Files at Shaka's paths that Shaka wrote; a file there without the marker is refused.
      def own_files
        present = @job.paths.select { |path| File.exist?(path) }
        foreign = present.reject { |path| File.read(path).include?(ScheduleJobs::MARKER) }
        raise ArgumentError, "#{foreign.join(', ')} was not written by install --schedule; move it aside first" if
          foreign.any?

        present
      end

      def refuse_existing(files, state)
        return if files.empty? && !state[:loaded]

        raise ArgumentError, 'Daily updates are already scheduled; run install --schedule off first' if
          files.any? && owned?(files, state)

        refuse_unowned(state)
      end

      def refuse_unowned(state)
        source = state[:path] || 'a file Shaka cannot see'
        raise ArgumentError, "A scheduled job named #{@job.name} is loaded from #{source}, which install --schedule " \
                             'did not write here; remove that job yourself'
      end

      def owned?(files, state)
        !state[:loaded] || files.any? { |file| state[:path] && same_file?(file, state[:path]) }
      end

      def same_file?(file, other) = File.exist?(other) && File.identical?(file, other)

      # A job that stays loaded keeps its files, so off can be retried.
      def unload
        failures = @job.stop.filter_map do |command|
          output, success = @runner.call(command)
          "#{command.join(' ')} failed: #{output.strip}" unless success
        end
        return unless scheduler_state[:loaded]

        raise ArgumentError, (failures.empty? ? 'The scheduled Shaka update is still loaded' : failures.join('; '))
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
