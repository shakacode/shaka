# frozen_string_literal: true

require 'time'
require_relative '../publication/phases'
require_relative '../publication/agent_time'
require_relative '../publication/task_timing'
require_relative '../publication/timeline_steps'
require_relative '../github/timings_comment'

module Shaka
  module TimingsReport
    # One merged pull request's measured time, read from its timings comment, or from the helper's own region of
    # its description when it was published before the hidden timing lines moved to the comment.
    # A pull request from a fork is skipped, because its author can edit those numbers.
    module PullRow
      module_function

      # Anyone can comment on a public pull request, so only a timings comment from an account with write access counts,
      # as only such an account could edit the description that carried these lines before.
      WRITERS = %w[OWNER MEMBER COLLABORATOR].freeze

      def call(pull)
        return if pull['isCrossRepository']

        # A person who saved the description in GitHub's editor may have left CRLF line endings.
        source = { 'body' => pull['body'].to_s.gsub("\r\n", "\n"), 'shaka_timings_comment' => comment(pull) }
        text = Publishing.timings_text(source)
        steps, dropped = TimelineSteps.from_text(text)
        sessions = AgentTime.from_text(text)
        return if steps.empty? && sessions.empty?

        { **pull.slice('number', 'url'), **span(source, pull), 'failed_validations' => failures(steps),
                                                               'failed_tests' => failed_tests(steps),
                                                               'dropped_steps' => dropped,
                                                               'buckets' => buckets(steps, sessions) }
      end

      # When it merged and how long it took from the recorded task start, or from opening without one.
      def span(source, pull)
        merged = Time.iso8601(pull['mergedAt'])
        started = TaskTiming.carried_from(source, merged)['task_started_at'] || Time.iso8601(pull['createdAt'])
        { 'merged_at' => merged.iso8601, 'task_to_merge_ms' => ((merged - started) * 1000).round }
      end

      # The oldest timings comment that carries the hidden lines, as the description command links the oldest.
      def comment(pull)
        Array(pull['comments']).filter_map do |comment|
          next unless comment.is_a?(Hash) && WRITERS.include?(comment['authorAssociation'])

          body = comment['body'].to_s
          [comment['createdAt'].to_s, body] if body.start_with?(TimingsComment::TIMINGS_MARK) &&
                                               Publishing.timings_comment('shaka_timings_comment' => body)
        end.min&.last
      end

      def failures(steps) = steps.count { |step| failed?(step) }

      def failed?(step) = step['command'] == 'evidence run' && !step['exit'].zero?

      # How many failed validation runs named each test class.
      def failed_tests(steps)
        steps.select { |step| failed?(step) }.flat_map { |step| step['failed_tests'] || [] }.tally
      end

      # Milliseconds per named bucket: each kind of step, each validation phase, and each kind of agent time.
      def buckets(steps, sessions)
        totals = Hash.new(0)
        steps.each { |step| step_time(totals, step) }
        phases = Phases.combine(steps.filter_map { |step| step['phases'] })
        phases.each { |name, value| totals["Validation phase: #{name}"] += value }
        sessions.each { |entry| agent_time(totals, entry) }
        totals.reject { |_name, value| value.zero? }
      end

      def step_time(totals, step)
        totals[TimelineSteps::NAMES.fetch(step['command'])] += step['duration_ms']
        totals['Machine asleep during steps'] += step['duration_ms'] - step['awake_ms'] if step['awake_ms']
      end

      def agent_time(totals, entry)
        totals['Agent working'] += entry['active_ms']
        totals['Agent: model'] += entry['model_ms']
        entry['tools'].each { |category, value| totals["Agent: #{AgentTime::LABELS.fetch(category)}"] += value }
        totals['Agent waiting on questions'] += entry['waiting_ms']
      end
    end
  end
end
