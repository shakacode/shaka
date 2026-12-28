# frozen_string_literal: true

require 'json'
require 'yaml'

module Shaka
  module Evaluation
    # Cumulative app-server counters include previous turns. Keep only the PR boundary and latest totals.
    class FirstTaskUsage
      CARD = File.expand_path('../../../../skills/shaka/config/model-rates.yml', __dir__)
      COUNTERS = %w[inputTokens cachedInputTokens outputTokens].freeze

      def initialize(model)
        prices = YAML.safe_load_file(CARD).fetch('openai').fetch('models').fetch(model).fetch('api')
        @input, @read, @output = prices.map { |price| Rational(price) }
      end

      def report(lines)
        lines.each { |line| observe(JSON.parse(line)) }
        raise ArgumentError unless @opened && @latest && @updates > @opening_updates

        { through_open: stage(@opened, @opening_time - @start),
          after_open: stage(@latest.zip(@opened).map { |a, b| a - b }, @finish - @opening_time) }
      end

      private

      def observe(event)
        time = event['emittedAtMs']
        clock(time) if time
        params = event.fetch('params', {})
        case event['method']
        when 'thread/tokenUsage/updated' then usage(params.fetch('tokenUsage').fetch('total'))
        when 'item/completed' then completed(params.fetch('item'), time)
        end
      end

      def clock(time)
        raise ArgumentError unless time.is_a?(Integer) && time >= (@finish || 0)

        @start ||= time
        @finish = time
      end

      def opening?(item)
        item['type'] == 'commandExecution' && item['exitCode']&.zero? &&
          item.fetch('command').match?(/\bpr\s+open\s/) &&
          item['aggregatedOutput'].to_s.match?(%r{https://github\.com/[\w.-]+/[\w.-]+/pull/\d+})
      end

      def completed(item, time)
        return unless opening?(item)

        raise ArgumentError if @opened || !time || !@latest

        @opened = @latest
        @opening_time = time
        @opening_updates = @updates
      end

      def usage(total)
        values = total.fetch_values(*COUNTERS)
        raise ArgumentError unless values.all? { |v| v.is_a?(Integer) && v >= 0 }

        validate_change(values) if @latest
        raise ArgumentError if values[1] > values[0]

        @latest = values
        @updates = @updates.to_i + 1
      end

      def validate_change(values)
        differences = values.zip(@latest).map { |a, b| a - b }
        raise ArgumentError if differences.any?(&:negative?) || differences[1] > differences[0]
      end

      def stage(values, elapsed)
        input, cached, output = values
        raise ArgumentError if cached > input

        neutral = (input * @input) + (output * @output)
        { elapsed_ms: elapsed, cached_input: cached, uncached_input: input - cached, output: output,
          cache_neutral_dollars: neutral.fdiv(1_000_000),
          billed_dollars: (neutral - (cached * (@input - @read))).fdiv(1_000_000) }
      end
    end
  end
end
