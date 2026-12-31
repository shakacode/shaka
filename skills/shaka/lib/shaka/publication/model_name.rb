# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Tells a model family, such as the GPT-6 that Codex's own prompt names, from a model a host can run.
  # It knows families only; a full ID it has never seen passes, so a new model needs no change here.
  module ModelName
    VERSION = /-?\d+(?:[.-]\d+)?/
    # Bare GPT names through GPT-5 were real models. From GPT-6 on, every model adds a name such as gpt-6-sol.
    FAMILY = /\A(?:codex|grok|deepseek|(?:gemini|claude)(?:#{VERSION})?|gpt(?:(?!-?[1-5](?:\D|\z))#{VERSION})?
                 |(?:claude-)?(?:opus|sonnet|haiku|fable))\z/ix

    module_function

    # The checkpoint takes any text, so GPT 6 reads like GPT-6, and so does the label the PR's first line adds.
    def family?(value)
      value.is_a?(String) && value.strip.delete_suffix('(configured)').strip.gsub(/[\s_]+/, '-').match?(FAMILY)
    end

    def refuse_family!(value, field)
      return unless family?(value)

      raise Error, "#{field}: #{value.strip} names a model family, not a model. Supply the full model ID the host " \
                   'lists, such as gpt-6-sol.'
    end
  end
end
