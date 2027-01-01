# frozen_string_literal: true

module Shaka
  # Antigravity writes a CHECKPOINT step when it compacts a conversation, with token counters but no model.
  # Usage rows price it as the model of the response before it. Other readers of a transcript, such as
  # review attribution, still see a step without a model.
  module AntigravityCompaction
    NOTE = 'Antigravity records no model when it compacts a conversation. Each compaction here is priced as ' \
           'the model of the response before it, which is an assumption.'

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
