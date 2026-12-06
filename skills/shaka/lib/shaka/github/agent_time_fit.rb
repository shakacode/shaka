# frozen_string_literal: true

require 'json'
require_relative '../publication/agent_time'

module Shaka
  # Wait times are optional detail in the hidden agent-time line. When a description would pass GitHub's length
  # limit, they are left out before any usage is archived, so the line is no longer than a totals-only one and
  # never blocks an update or adds an archive comment. Every session and total stays as rendered.
  module AgentTimeFit
    module_function

    def fit(body, limit)
      return body if body.length <= limit

      # The first whole line of its kind after the region opens, the one AgentTime.read reads.
      open = body.index(Publishing::OPEN_MARK)
      hidden = open && AgentTime::HIDDEN.match(body, open)
      line = hidden && totals_only(hidden[1])
      line ? body[0...hidden.begin(0)] + line + body[hidden.end(0)..] : body
    end

    def totals_only(json)
      data = JSON.parse(json)
      sessions = data['sessions'] if data.is_a?(Hash)
      return unless sessions.is_a?(Array)

      kept = sessions.map { |entry| entry.is_a?(Hash) ? entry.except(*AgentTime::INTERVALS) : entry }
      "<!-- agent-time #{JSON.generate(data.merge('sessions' => kept))} -->"
    rescue JSON::ParserError
      nil
    end
  end
end
