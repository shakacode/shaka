# frozen_string_literal: true

require 'json'
require_relative 'cost_estimate'

module Shaka
  # Machine-readable usage columns for the description table.
  module UsageJsonReport
    def self.format_option(flags, options)
      flags.on('--format NAME', %w[markdown json], 'markdown (default) or json') do |value|
        options[:format] = value
      end
    end

    JSON_METRICS = [
      %w[input input_tokens],
      %w[cached_input cached_input_tokens],
      %w[output output_tokens],
      %w[reasoning_output reasoning_output_tokens],
      %w[cache_writes cache_write_input_tokens]
    ].freeze

    def json_document
      estimate = cost_estimate
      data = estimate.snapshot
      columns = json_columns(estimate, data)
      # The record keeps prices and coverage gaps, so a carried report keeps both. It leaves out the
      # response count, which its identity already lists, so repeated runs share one note.
      record = json_identity(estimate).merge(
        'columns' => columns, 'note' => json_note(estimate, data, with_count: false),
        'covers_task' => @options[:all_turns] == true || @options.key?(:since_time)
      )
      { 'note' => json_note(estimate, data), 'columns' => columns, 'record' => record }
    end

    # Price each response with its own model and effort, so overlapping snapshots can be unioned.
    def response_records
      validate_journal_selection!
      return [json_document.fetch('record')] if @selected_responses.empty?

      map_response_records(cost_estimate.opencode_cost_incomplete?)
    end

    private

    def validate_journal_selection!
      raise Error, 'Selected usage turns matched no native responses.' unless unmatched_turns.empty?
      raise Error, 'Session aggregates cannot become response journal records.' if aggregate_selected?
    end

    def aggregate_selected? = @selected_responses.values.any? { |record| record['aggregate'] }

    def map_response_records(unpriced_opencode)
      original = @selected_responses
      original_responses = @responses
      original.map { |id, response| response_record(id, journal_response(response, unpriced_opencode)) }
    ensure
      @selected_responses = original
      @responses = original_responses
    end

    # Preserve OpenCode's selection-wide all-or-nothing cost rule when emitting per-response records.
    def journal_response(response, unpriced_opencode)
      usage = response['usage']
      return response unless unpriced_opencode && usage.is_a?(Hash) && usage['native_cost_source'] == 'opencode'

      response.merge('usage' => usage.merge('native_cost_usd' => nil))
    end

    # A recorded price on a per-response record with no token counter is still distinct work,
    # while session aggregates stay unmeasured without readable token counters.
    def json_identity(estimate)
      ids = @selected_responses.filter_map do |id, record|
        id if measured_response?(record) || (!record['aggregate'] && estimate.priced_native_response?(record))
      end
      record_identity.merge('responses' => ids.map { |id| response_digest(id) })
    end

    def response_record(id, response)
      @selected_responses = { id => response }
      @responses = [response]
      json_document.fetch('record')
    end

    def json_note(estimate, data, with_count: true)
      scope = with_count ? "#{count}. Scope: #{turn_scope}." : "Scope: #{turn_scope}."
      [estimate.narrative_for(data), *source_notes, reviewer_coverage.strip,
       "Native usage is PARTIAL. #{scope}"].join("\n\n")
    end

    def source_notes
      compacted = @responses.any? { |record| record['assumed_model'] }
      [@source.class::NOTE, *(AntigravityCompaction::NOTE if compacted)]
    end

    def json_columns(estimate, data)
      headers = estimate.column_headers(data[:columns])
      data[:columns].each_with_index.map do |column, index|
        json_column(estimate, column, data[:groups][index] || [], headers.fetch(index))
      end
    end

    def json_column(estimate, column, group, header)
      cells = {
        'label' => "#{header} #{@options[:contribution]}",
        'provider' => safe(column[:provider]), 'model' => safe(column[:model]),
        'routed' => safe(column[:routed]), 'effort' => safe(column[:effort]),
        'credits' => estimate.display(column, :credits, 'credits'),
        'usd' => estimate.display(column, :api, '$')
      }
      cells.merge(JSON_METRICS.to_h { |name, field| [name, total_field(group, field).to_s] })
    end
  end
end
