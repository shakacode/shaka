# frozen_string_literal: true

require_relative '../local_review/evidence'
require_relative '../local_review/finding'

module Shaka
  # Projects a machine-only model out of public evidence while keeping the exact local invocation.
  class LocalReviewPublicModel
    PLACEHOLDER = 'REDACTED'

    def self.from(result) = new(result['machine_model'] || result.dig('task_overrides', 'machine_model'))

    def self.for_rounds(rounds)
      new(rounds.grep(Hash).filter_map { |round| round['machine_model'] })
    end

    def initialize(model)
      @models = Array(model).grep(String).reject(&:empty?).uniq.sort_by { |name| -name.size }
      @pattern = Regexp.union(@models) unless @models.empty?
    end

    def identity(reviewer)
      return reviewer unless @pattern && reviewer.is_a?(String)

      cli, slash, rest = reviewer.partition('/')
      model, hash, effort = rest.partition('#')
      return reviewer if slash.empty? || !@models.include?(model)

      "#{cli}/#{PLACEHOLDER}#{hash}#{effort}"
    end

    def text(value)
      return value unless @pattern && value.is_a?(String)

      value.gsub(/(?<![[:alnum:]_-])(?:#{@pattern})(?![[:alnum:]_-])/, PLACEHOLDER)
    end

    def finding(record)
      return record unless @pattern && record.is_a?(Hash)

      fields = record.slice('summary', 'note', 'decision').transform_values { |value| text(value) }
      actor = record['by']
      fields['by'] = actor.merge('name' => text(actor.fetch('name'))) if actor.is_a?(Hash) && actor.key?('name')
      record.merge(fields)
    end

    def findings(value, label)
      LocalReviewFinding.list(PublicationText.list(value, label).map { |item| finding(item) }, label)
    end

    def report(raw)
      return raw unless @pattern

      footer = raw.match(LocalReviewEvidence::ATTESTATION)
      start = footer.begin(2)
      prose_end = footer.begin(0)
      text(raw[0...prose_end]) + raw[prose_end...start] + identity(footer[2]) + raw[footer.end(2)..]
    end

    def usage(record)
      return record unless @pattern

      columns = record.fetch('columns').map do |column|
        column.merge(column.slice('label', 'model', 'routed').transform_values { |value| text(value) })
      end
      record.merge('columns' => columns, 'note' => text(record.fetch('note')))
    end
  end
end
