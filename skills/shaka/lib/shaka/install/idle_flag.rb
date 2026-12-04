# frozen_string_literal: true

require_relative 'idle'

module Shaka
  module Install
    # --if-idle lets a scheduled `install --update` skip a run while Shaka is in use, so an update does not
    # change the files an open chat is reading.
    module IdleFlag
      def idle_options(options)
        options.on('--if-idle', 'With --update, skip when Shaka ran in the last hour') { @options[:if_idle] = true }
      end

      def validate_idle
        raise ArgumentError, '--if-idle requires --update' if @options[:if_idle] && @actions != [:update]
      end

      def perform
        busy = Idle.recent_call if @options[:if_idle]
        return super unless busy

        puts "Skipped the update: Shaka ran at #{busy.utc.iso8601}, within the last hour."
        true
      end
    end
  end
end
