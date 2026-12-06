# frozen_string_literal: true

require_relative '../publication/agent_time'

module Shaka
  # Wait times are optional detail in the hidden agent-time line. When a description would pass GitHub's length
  # limit, the oldest are dropped first, before any usage is archived, so they never block an update or add an
  # archive comment. Every total stays.
  module AgentTimeFit
    module_function

    def fit(body, limit)
      return body if body.length <= limit

      line = Publishing.managed_region(body).to_s[AgentTime::HIDDEN]
      sessions = AgentTime.read(body)
      return body if !line || sessions.empty?

      replace(body, line, trim(sessions, line.length - (body.length - limit)))
    end

    # The hidden line is replaced where it sits inside the region, never a copy a person wrote above it.
    def replace(body, line, fitted)
      start = body.index(line, body.index(Publishing::OPEN_MARK))
      body[0...start] + fitted + body[(start + line.length)..]
    end

    # Drops the oldest interval of any kind or session until the line fits its room or none is left.
    def trim(sessions, room)
      line = AgentTime.hidden(sessions)
      while line.length > room && (list = oldest(sessions))
        list.shift
        line = AgentTime.hidden(sessions)
      end
      line
    end

    def oldest(sessions)
      sessions.flat_map { |entry| AgentTime::INTERVALS.filter_map { |key| entry[key] } }.reject(&:empty?)
              .min_by(&:first)
    end
  end
end
