# frozen_string_literal: true

require 'json'
require_relative '../publication/agent_time'

module Shaka
  # Wait times are optional detail in the hidden agent-time line. When a description would pass GitHub's length
  # limit, they are left out before any usage is archived, so the line is no longer than a totals-only one and
  # never blocks an update or adds an archive comment. Every session and total stays as rendered.
  module AgentTimeFit
    module_function

    # `authored` is the content the description's author supplied; a line found in it is theirs, such as an
    # example, and is never the generated one. Without it, as in a usage-only refresh, nothing is fitted, so
    # author text is never edited.
    def fit(body, limit, authored:)
      return body if body.length <= limit || authored.nil?

      hidden = hidden_line(body, texts(authored))
      line = hidden && totals_only(hidden[1])
      line ? body[0...hidden.begin(0)] + line + body[hidden.end(0)..] : body
    end

    # The first whole line of its kind inside the one managed region that the author did not write; text a
    # person wrote before or after the region is never touched.
    def hidden_line(body, authored)
      return unless Publishing.managed_region(body)

      at = body.index(Publishing::OPEN_MARK)
      close = body.rindex(Publishing::CLOSE_MARK)
      while (hidden = AgentTime::HIDDEN.match(body, at)) && hidden.end(0) <= close
        return hidden if authored.none? { |text| text.include?(hidden[0]) }

        at = hidden.end(0)
      end
    end

    def texts(value)
      case value
      when String then [value]
      when Hash then value.values.flat_map { |item| texts(item) }
      when Array then value.flat_map { |item| texts(item) }
      else []
      end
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
