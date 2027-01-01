# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Names the kind of change, and for a fix or enhancement who notices it, beside the recommendation. The list is
  # fixed so the same kind of change reads the same on every pull request.
  module ChangeType
    MARKS = {
      'bug fix for end users' => '🐛', 'bug fix for admins' => '🐛',
      'enhancement for end users' => '✨', 'enhancement for admins' => '✨',
      'maintenance: tech debt' => '🔧', 'maintenance: dependencies' => '🔧',
      'maintenance: tests and CI' => '🔧', 'maintenance: operations' => '🔧',
      'documentation' => '📝'
    }.freeze

    module_function

    def lead(content)
      raise Error, 'Publication description requires intent.' unless (intent = content['intent']).is_a?(Hash)

      type = intent['change_type']
      mark = MARKS.fetch(type) do
        raise Error, "Publication intent change_type must be one of: #{MARKS.keys.join(', ')}."
      end
      # capitalize would lowercase CI.
      "#{mark} **#{type.sub(/\A./, &:upcase)}**"
    end
  end
end
