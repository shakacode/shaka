# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/usage/cost_estimate'

module AnthropicCostFixture
  ANTHROPIC_LINK = 'platform.claude.com/docs/en/about-claude/pricing'
  ANTHROPIC_FAST_LINK = 'platform.claude.com/docs/en/build-with-claude/fast-mode'

  private

  def estimate(record)
    Shaka::CostEstimate.new([record], inclusive_input: false).report
  end

  def without(record, *fields)
    fields.each { |field| record['usage'].delete(field) }
    record
  end

  def anthropic_record(configuration: %w[anthropic UNKNOWN claude-opus-5 xhigh], billing: 'standard',
                       writes: 12, writes_1h: 4, searches: 0)
    { 'configuration' => configuration, 'billing_mode' => billing,
      'usage' => { 'input_tokens' => 100, 'cached_input_tokens' => 40, 'cache_write_input_tokens' => writes,
                   'cache_write_5m_input_tokens' => writes - writes_1h,
                   'cache_write_1h_input_tokens' => writes_1h, 'output_tokens' => 20,
                   'reasoning_output_tokens' => 5, 'web_search_requests' => searches } }
  end
end
