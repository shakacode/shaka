# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Tells the family names agents have recorded, such as the GPT-6 that Codex's own prompt names, from a model a
  # host can run. It lists only names seen on pull requests, so an ID Shaka has never seen passes.
  module ModelName
    FAMILY = /\A(?:codex|gpt(?:-?6(?:[.-]\d+)?)?)\z/i

    module_function

    # The checkpoint takes any text, so a spaced name such as GPT 6 reads like the hyphenated one.
    def family?(value) = value.is_a?(String) && value.strip.gsub(/[\s_]+/, '-').match?(FAMILY)

    def refuse_family!(value, field)
      return unless family?(value)

      raise Error, "#{field}: #{value.strip} names a model family, not a model. Supply the full model ID the host " \
                   'lists, such as gpt-6-sol.'
    end
  end
end
