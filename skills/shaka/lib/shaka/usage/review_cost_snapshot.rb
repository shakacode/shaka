# frozen_string_literal: true

require 'digest'
require 'json'
require_relative '../publication/managed_region'
require_relative '../error'
require_relative 'usage_details_block'

module Shaka
  # Only stable cost inputs ride in the PR. Raw comments and token descriptions never do.
  module ReviewCostSnapshot
    PREFIX = '<!-- shaka:review-costs:'
    MARKER = /^<!-- shaka:review-costs:v1 (.+) -->$/
    LEDGER = /\Alocal-review-loop-[a-f0-9]{12}-[a-f0-9]{12}\z/
    INVALID = 'Saved review costs are malformed or belong to another PR. Restore the original usage section.'
    METRICS = %w[input cached_input cache_writes output reasoning_output].map { |key| key.tr('_', ' ') }.freeze
    FIELDS = [/\A[a-f0-9]{40}\z/, /\A[a-z0-9_-]+\z/, /\A[a-f0-9]{64}\z/, /\A\$\d+\.\d{2}(?: \(partial\))?\z/].freeze

    module_function

    # Never attest to a preview whose usage section was silently replaced or dropped.
    def preview(content, root)
      history = content['usage'][:review_history] if content['usage'].is_a?(Hash)
      return yield(content) unless root && history

      rendered = yield(content)
      return rendered if rendered.include?(history.marker)

      raise Error, PREVIEW_GAP
    rescue Error => e
      raise unless e.message.include?('unknown fields: review_history')

      raise Error, PREVIEW_GAP
    end

    PREVIEW_GAP = 'This rendering preview cannot carry recovered review costs. Update the preview branch ' \
                  'and retry. No description was published.'

    def fingerprint(text)
      cells = text.to_s.split('<br>')
      return unless cells.size == METRICS.size
      return unless cells.zip(METRICS).all? { |cell, metric| cell.match?(/\A[0-9][0-9,]* #{metric}\z/) }

      Digest::SHA256.hexdigest(text)
    end

    def load(pull)
      region = Publishing.managed_region(pull['body'].to_s.gsub("\r\n", "\n")).to_s
      bounds = UsageDetailsBlock.range(region)
      unless bounds
        raise Error, INVALID if region.include?(UsageDetailsBlock::OPENING) && region.match?(MARKER)

        return
      end

      region = region[bounds]
      return unless region.include?(PREFIX)

      parse(region, pull)
    end

    def parse(region, pull)
      json = region[MARKER, 1]
      raise Error, INVALID unless region.scan(PREFIX).one? && json

      decode(JSON.parse(json), scope(pull))
    rescue JSON::ParserError
      raise Error, INVALID
    end

    def decode(value, scope)
      raise Error, INVALID unless value.is_a?(Array) && value.size == 2 && value.first == scope

      decode_ledgers(value.last)
    end

    def decode_ledgers(data)
      raise Error, INVALID unless data.is_a?(Hash) && data.keys.all?(LEDGER)

      data.transform_values { |rows| restore(rows) unless rows.nil? }
    end

    def marker(pull, ledgers)
      data = ledgers.transform_values { |rows| rows&.map(&:deconstruct) }
      "#{PREFIX}v1 #{JSON.generate([scope(pull), data])} -->"
    end

    def scope(pull)
      repo = pull.dig('base', 'repo', 'full_name')
      number = pull['number']
      raise Error, INVALID unless repo.to_s.match?(%r{\A[\w.-]+/[\w.-]+\z}) && number.is_a?(Integer) && number.positive?

      [repo, number]
    end

    def restore(rows)
      raise Error, INVALID unless rows.is_a?(Array) && !rows.empty?

      rows.map do |row|
        raise Error, INVALID unless valid?(row)

        ReviewCostTables::Round.new(*row)
      end
    end

    def valid?(row)
      return false unless row.is_a?(Array) && row.size == FIELDS.size

      row.zip(FIELDS).all? { |value, pattern| value.nil? || (value.is_a?(String) && pattern.match?(value)) }
    end
  end
end
