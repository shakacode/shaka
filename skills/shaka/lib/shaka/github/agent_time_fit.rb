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

      hidden = hidden_line(body)
      sessions = AgentTime.read(body)
      return body if !hidden || sessions.empty?

      splice(body, hidden, trim(sessions, hidden[0].length - (body.length - limit)))
    end

    def splice(body, match, text) = body[0...match.begin(0)] + text + body[match.end(0)..]

    # The first whole line of its kind after the region opens, the one AgentTime.read reads; a copy quoted
    # inside other text, or written above the region, is never replaced.
    def hidden_line(body)
      open = body.index(Publishing::OPEN_MARK)
      open && AgentTime::HIDDEN.match(body, open)
    end

    # Drops the oldest interval of any kind or session until the line fits its room. When none is left and the
    # empty lists still do not fit, the lists go too, so the line is no longer than before intervals were kept.
    def trim(sessions, room)
      line = AgentTime.hidden(sessions)
      while line.length > room && (list = oldest(sessions))
        list.shift
        line = AgentTime.hidden(sessions)
      end
      line.length > room ? AgentTime.hidden(sessions.map { |entry| entry.except(*AgentTime::INTERVALS) }) : line
    end

    def oldest(sessions)
      sessions.flat_map { |entry| AgentTime::INTERVALS.filter_map { |key| entry[key] } }.reject(&:empty?)
              .min_by(&:first)
    end
  end
end
