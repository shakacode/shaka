# frozen_string_literal: true

module Shaka
  # One cost column per configuration and billing mode.
  module CostColumns
    # Hosts whose recorded cost is named in the report; any other recorded cost is Pi's.
    NAMED_NATIVE_SOURCES = %w[openrouter claude-code opencode].freeze
    OPENCODE_UNAVAILABLE = 'OpenCode recorded cost missing or invalid'
    OPENCODE_CONFLICT = 'OpenCode recorded cost conflicted across copies'
    OPENCODE_RESPONSE_CONFLICT = 'OpenCode response copies conflicted'
    OPENCODE_UNMEASURED = 'OpenCode recorded cost unavailable without readable token counters'

    # Single linear pass across the selection so incomplete sessions do not scan quadratically.
    def opencode_unavailable_reason
      reasons = @responses.filter_map do |record|
        usage = record['usage']
        next unless opencode_source?(usage)

        opencode_record_reason(usage) unless valid_native_cost?(usage['native_cost_usd'])
      end
      reasons.empty? ? nil : reasons.uniq.join('; ')
    end

    private

    def column(key, group, reasons)
      configuration, billing = key
      provider, model, routed, effort = configuration
      { provider: provider, model: billed_model(provider, billing, model),
        routed: billed_routed(provider, billing, routed), effort: effort,
        billing: billing, native: native_cost?(group), native_sources: native_sources(group),
        recorded_native: native_recorded?(group), custom: custom_provider?(provider, model) }
        .merge(priced_totals(group, reasons, provider, model))
    end

    def priced_totals(group, reasons, provider, model)
      credits, credit_reason, credits_partial = total(group, :credits)
      api, api_reason, api_partial = total(group, :api)
      reasons << credit_reason if credit_reason && keep_credit_reason?(provider, model, credits, group)
      reasons << api_reason if api_reason
      { credits: credits, api: api, credits_partial: credits_partial, api_partial: api_partial }
    end

    def billed_model(provider, billing, model)
      provider == 'cursor' && billing == 'fast' && model.is_a?(String) ? "#{model}-fast" : model
    end

    # Anthropic names no configured model, so its fast column is distinguished on the routed one.
    def billed_routed(provider, billing, routed)
      provider == 'anthropic' && billing == 'fast' && routed.is_a?(String) ? "#{routed}-fast" : routed
    end

    # Any priced native cost needs the note, including one beside unpriced responses.
    def native_cost?(group)
      group.any? { |record| priced_native?(record['usage']) }
    end

    def native_recorded?(group)
      group.any? { |record| record['usage'].is_a?(Hash) && record['usage'].key?('native_cost_usd') }
    end

    def native_sources(group)
      group.filter_map do |record|
        usage = record['usage']
        next unless priced_native?(usage)

        source = usage['native_cost_source']
        NAMED_NATIVE_SOURCES.include?(source) ? source : 'pi'
      end.uniq
    end

    def priced_native?(usage)
      return false if opencode_source?(usage) && @opencode_unavailable_reason

      usage.is_a?(Hash) && valid_native_cost?(usage['native_cost_usd'])
    end

    def valid_native_cost?(value)
      value.is_a?(Numeric) && value.real? && value.finite? && value >= 0
    end

    def opencode_source?(usage)
      usage.is_a?(Hash) && usage['native_cost_source'] == 'opencode'
    end

    def native_unavailable_reason(usage)
      opencode_source?(usage) ? opencode_record_reason(usage) : 'Native nominal cost unavailable'
    end

    def opencode_record_reason(usage)
      return OPENCODE_UNAVAILABLE unless usage.is_a?(Hash)
      return usage['opencode_unavailable_reason'] if usage['opencode_unavailable_reason'].is_a?(String)
      return OPENCODE_CONFLICT if usage['cost_conflict'] == true
      return OPENCODE_RESPONSE_CONFLICT if usage['response_conflict'] == true

      usage['unmeasured_tokens'] == true ? OPENCODE_UNMEASURED : OPENCODE_UNAVAILABLE
    end

    def keep_credit_reason?(provider, model, credits, group)
      credits || (provider == 'openai' && @rate_card.openai_model?(model) && !native_recorded?(group))
    end

    def blank_column
      { provider: nil, model: nil, routed: nil, effort: nil, billing: nil, credits: nil, api: nil, native: false,
        recorded_native: false, custom: false, credits_partial: false, api_partial: false }
    end
  end
end
