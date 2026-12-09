# frozen_string_literal: true

require_relative '../local_review/evidence'
require_relative '../local_review/finding'
require_relative '../local_review/public_triage'

module Shaka
  # Projects private requested models out of public evidence while keeping the exact local invocation.
  class LocalReviewPublicModel
    PLACEHOLDER = 'REDACTED'

    def self.from(result) = new(models(result))

    def self.for_rounds(rounds)
      new(rounds.grep(Hash).flat_map { |round| models(round) })
    end

    def self.models(result)
      [result['machine_model'] || result.dig('task_overrides', 'machine_model'), result['unverified_model']].compact
    end
    private_class_method :models

    def initialize(model)
      @models = Array(model).grep(String).reject(&:empty?).uniq.sort_by { |name| -name.size }
      @pattern = Regexp.union(@models) unless @models.empty?
    end

    def identity(reviewer, provider: nil)
      return reviewer unless @pattern && reviewer.is_a?(String)

      cli, slash, rest = reviewer.partition('/')
      model, hash, effort = rest.partition('#')
      return reviewer if slash.empty? || !@models.include?(model)

      "#{cli}/#{public_model_name(model, provider)}#{hash}#{effort}"
    end

    def text(value)
      return value unless @pattern && value.is_a?(String)

      value.gsub(/(?<![[:alnum:]_-])(?:#{@pattern})(?![[:alnum:]_-])/, PLACEHOLDER)
    end

    def hint(value, number)
      return if value.nil? || value == ''

      unless value.is_a?(String) && !value.match?(/[\r\n]/)
        raise Error, "Round #{number} hint must be single-line text."
      end

      LocalReviewPublicTriage.code(text(value.strip)) unless value.strip.empty?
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
      rendered = text(raw[0...prose_end]) + raw[prose_end...start] + footer_reviewer(footer) + raw[footer.end(2)..]
      raise Error, 'Model redaction produced an invalid public review attestation.' unless
        LocalReviewEvidence.attestation(rendered)

      rendered
    end

    def usage(record)
      return record unless @pattern

      columns = record.fetch('columns').map do |column|
        column.merge(column.slice('label', 'model', 'routed').transform_values { |value| text(value) })
      end
      record.merge('columns' => columns, 'note' => text(record.fetch('note')))
    end

    private

    def footer_reviewer(footer)
      return footer[2] unless footer[5]

      identity(footer[2], provider: LocalReviewEvidence.provider(footer))
    end

    # A fresh host's model namespace can supply the provider declared in the footer.
    def public_model_name(model, provider)
      prefix, slash, = model.partition('/')
      return "#{prefix}/#{PLACEHOLDER}" unless slash.empty? || !prefix.casecmp?(provider.to_s)

      PLACEHOLDER
    end
  end
end
