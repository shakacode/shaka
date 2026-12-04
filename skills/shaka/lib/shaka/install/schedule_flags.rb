# frozen_string_literal: true

require_relative 'idle'
require_relative 'locations'
require_relative 'schedule'

module Shaka
  module Install
    # The install flags that turn the daily update on or off, and the idle check that job runs with.
    module ScheduleFlags
      def schedule_options(options)
        options.on('--schedule CHOICE',
                   'daily or off: a daily update that skips runs after recent Shaka use') do |value|
          @options[:schedule] = value
        end
        options.on('--if-idle', 'With --update, skip when Shaka ran in the last hour') { @options[:if_idle] = true }
      end

      def validate_schedule
        raise ArgumentError, '--if-idle requires --update' if @options[:if_idle] && @actions != [:update]
        return unless @options[:schedule] && schedule_mixed?

        raise ArgumentError, 'Use --schedule alone or with --directory'
      end

      def perform
        if @options[:schedule]
          Schedule.new(directory: @options[:directory] || File.join(Dir.home, Locations::SOURCE))
                  .apply(@options[:schedule])
        elsif @options[:if_idle] && (busy = Idle.recent_call)
          puts "Skipped the update: Shaka ran at #{busy.utc.iso8601}, within the last hour."
        else
          return super
        end
        true
      end

      private

      def schedule_mixed?
        @actions.any? || @options[:take_over] || @options[:agents].any? || @options[:names] != ['shaka'] ||
          !@options.values_at(:skills_dir, :repository, :branch, :release, :session_hook).compact.empty?
      end
    end
  end
end
