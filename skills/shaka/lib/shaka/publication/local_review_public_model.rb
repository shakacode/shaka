# frozen_string_literal: true

require_relative '../local_review/evidence'
require_relative '../local_review/finding'

module Shaka
  # Projects a machine-only model out of public evidence while keeping the exact local invocation.
  class LocalReviewPublicModel
    PLACEHOLDER = 'REDACTED'

    def self.from(result) = new(result['machine_model'] || result.dig('task_overrides', 'machine_model'))

    def self.reviewer(result) = from(result).identity(result.fetch('reviewer'))

    def initialize(model)
      @model = model if model.is_a?(String) && !model.empty?
    end

    def identity(reviewer)
      return reviewer unless @model && reviewer.is_a?(String)

      cli, slash, rest = reviewer.partition('/')
      model, hash, effort = rest.partition('#')
      return reviewer if slash.empty? || model != @model

      "#{cli}/#{PLACEHOLDER}#{hash}#{effort}"
    end

    def text(value)
      return value unless @model && value.is_a?(String)

      value.gsub(/(?<![[:alnum:]_-])#{Regexp.escape(@model)}(?![[:alnum:]_-])/, PLACEHOLDER)
    end

    def finding(record)
      return record unless @model && record.is_a?(Hash)

      fields = record.slice('summary', 'note', 'decision').transform_values { |value| text(value) }
      actor = record['by']
      fields['by'] = actor.merge('name' => text(actor.fetch('name'))) if actor.is_a?(Hash) && actor.key?('name')
      record.merge(fields)
    end

    def findings(value, label)
      LocalReviewFinding.list(PublicationText.list(value, label).map { |item| finding(item) }, label)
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
