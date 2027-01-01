# frozen_string_literal: true

module Shaka
  # Names the models a Claude CLI result used.
  module ClaudePrintModels
    # A multi-entry token aggregate has no single model that can safely price it, so it names them all.
    # No rate card lists the joined name.
    def routed_model(record)
      return unless record.is_a?(Hash)

      usage = record['modelUsage']
      return joined_models(usage) if usage.is_a?(Hash) && usage.size > 1

      present_name(record['model']) || model_usage(usage)
    end

    # Aggregate usage describes the whole review; preserve partial model evidence explicitly.
    def model_attribution(record)
      return unless record.is_a?(Hash)

      usage = record['modelUsage']
      direct = present_name(record['model'])
      return aggregate_model_attribution(usage, direct) if usage.is_a?(Hash) && usage.size > 1

      direct || shared_model_usage(usage)
    end

    private

    def joined_models(usage)
      models = canonical_models(usage)
      models.uniq.sort.join('+') if models.all?
    end

    def model_usage(usage)
      return unless usage.is_a?(Hash) && usage.size == 1

      entry = usage.values.first
      present_name(entry['canonicalModel']) if entry.is_a?(Hash)
    end

    def shared_model_usage(usage)
      models = canonical_models(usage)
      shared(models) if models&.all?
    end

    def shared(models)
      models = models.uniq.sort
      models.one? ? models.first : "shared: #{models.join(', ')}"
    end

    def aggregate_model_attribution(usage, direct)
      models = canonical_models(usage)
      return incomplete_model_attribution(direct) if models.any?(&:nil?)

      direct = canonical_direct_model(direct, usage)
      shared((models + [direct]).compact)
    end

    def canonical_direct_model(direct, usage)
      return direct unless direct

      entry = usage[direct]
      entry.is_a?(Hash) ? present_name(entry['canonicalModel']) || direct : direct
    end

    def incomplete_model_attribution(direct)
      "#{direct} (other models unknown)" if direct
    end

    def canonical_models(usage)
      return unless usage.is_a?(Hash) && !usage.empty?

      usage.values.map { |entry| present_name(entry['canonicalModel']) if entry.is_a?(Hash) }
    end

    def present_name(value)
      value if value.is_a?(String) && !value.strip.empty?
    end
  end
end
