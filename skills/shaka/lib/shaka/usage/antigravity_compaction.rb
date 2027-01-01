# frozen_string_literal: true

module Shaka
  # Antigravity writes a CHECKPOINT step when it compacts a conversation, with token counters but no model.
  # Usage rows take the model of the response before it. Other readers of a transcript, such as
  # review attribution, still see a step without a model.
  module AntigravityCompaction
    NOTE = 'Antigravity records no model when it compacts a conversation. Shaka assumes the model of the ' \
           'response before it, when that names one.'

    def self.with_models(steps)
      model = nil
      steps.map do |step|
        model = AntigravityTranscript.model(step) if AntigravityTranscript.response?(step)
        compaction?(step) && model ? step.merge('assumed_model' => model) : step
      end
    end

    def self.compaction?(step) = step['type'] == 'CHECKPOINT' && step['model'].nil?
  end
end
