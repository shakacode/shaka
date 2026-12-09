# frozen_string_literal: true

require_relative '../reviewer_identity'
require_relative 'evidence'

module Shaka
  # Projects a machine-only model out of public evidence while keeping the exact local invocation.
  class LocalReviewPublicModel
    PLACEHOLDER = 'REDACTED'

    def initialize(model)
      @model = model if model.is_a?(String) && !model.empty?
    end

    def identity(reviewer)
      return reviewer unless @model

      entry = ReviewerIdentity.parse(reviewer)
      return reviewer unless entry['model'] == @model

      ReviewerIdentity.identity(entry.merge('model' => PLACEHOLDER))
    end

    def text(value)
      return value unless @model && value.is_a?(String)

      value.gsub(/(?<![[:alnum:]_-])#{Regexp.escape(@model)}(?![[:alnum:]_-])/, PLACEHOLDER)
    end

    def report(raw)
      return raw unless @model

      footer = raw.match(LocalReviewEvidence::ATTESTATION)
      start = footer.begin(2)
      prose_end = footer.begin(0)
      text(raw[0...prose_end]) + raw[prose_end...start] + identity(footer[2]) + raw[footer.end(2)..]
    end

    def usage(record)
      return record unless @model

      columns = record.fetch('columns').map do |column|
        column.merge(column.slice('label', 'model', 'routed').transform_values { |value| text(value) })
      end
      record.merge('columns' => columns, 'note' => text(record.fetch('note')))
    end
  end
end
