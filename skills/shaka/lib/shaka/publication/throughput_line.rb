# frozen_string_literal: true

require 'json'
require 'time'

module Shaka
  # Renders the spend after the model line, the intervals in Timings, and reads the check start that begins them.
  module ThroughputLine
    # The head-commit fields earliest_start reads. The description and the watcher share them so both
    # agree on when CI started.
    HEAD_CHECKS = 'oid status { contexts { createdAt } } ' \
                  'checkSuites(first: 100) { nodes { createdAt checkRuns(first: 100) { nodes { startedAt } } } }'
    SPEND = ' - AI spend: '
    # Set only while updating a body that has no Missing values note; never written to the stats block.
    UNEXPLAINED = 'unexplained'
    UNAVAILABLE = 'not available'
    READY_UNVERIFIED = 't2_unverified'
    INTERVALS = '**This head:** '

    def line(state) = "#{marker(state)}\n#{INTERVALS}#{intervals(state)}"

    # Appended to the model line.
    def header(state) = "#{SPEND}#{shown_spend(state)}"

    # Appended to the estimated cost line: task start to merge once merged, otherwise to ready. Without a
    # task start the span is left off, and Missing values in the Shaka details fold says why; a body
    # published before that note existed keeps UNKNOWN until it is republished.
    def took(state)
      ended, label = state['t3'] ? [state['t3'], 'merged'] : [state['t2'], 'ready']
      return ' · ready pending' unless ended
      return (state[UNEXPLAINED] ? " · #{label} in UNKNOWN" : '') unless task_started?(state)

      span = ended == 'UNKNOWN' ? 'UNKNOWN' : interval(state['t0'], ended)
      " · #{label} in #{span}#{readiness_notice(state, label)}"
    end

    # No later update records a task start, so a Missing values note about it never goes stale.
    def task_started?(state) = !state['t0'].nil? && state['t0'] != 'UNKNOWN'

    def earliest_start(commit)
      return unless commit.is_a?(Hash)

      starts = Array(commit.dig('checkSuites', 'nodes')).flat_map { |suite| suite_starts(suite) } +
               status_starts(commit['status'])
      starts.filter_map { |value| plausible_time(value) }.min
    end

    def prompt_stamp(commit) = earliest_start(commit)&.utc&.iso8601

    def keep_earlier(seen, carried, key, head)
      previous = carried['head'] == head ? carried[key] : nil
      kept = parse_time(previous) if previous.is_a?(String) && previous != 'UNKNOWN'
      earlier = kept && (seen == 'UNKNOWN' || kept <= parse_time(seen))
      earlier ? previous : seen
    end

    def iso_timestamp(time) = time.utc.iso8601(time.nsec.zero? ? 0 : 9)

    private

    def carried_start(timeline, carried)
      recorded = carried['t0']
      recorded unless timeline['opened'] && parse_time(recorded)&.>(timeline['opened'])
    end

    def marker(state) = "<!-- shaka:stats #{JSON.generate(ordered(state))} -->"
    def ordered(state) = ThroughputStats::KEYS.filter_map { |key| [key, state[key]] if state.key?(key) }.to_h

    def intervals(state)
      "Prompt to CI #{prompt(state)} · CI to ready #{ci(state)} · Ready to merged #{merged(state)}" \
        "#{' · Ready time unverified' if unverified_readiness?(state)}"
    end

    def unverified_readiness?(state) = state[READY_UNVERIFIED] == 'true'

    def readiness_notice(state, label)
      ' (unverified)' if label == 'ready' && unverified_readiness?(state)
    end

    def shown_spend(state) = spend_text?(state['spend']) ? state['spend'] : 'UNKNOWN'
    def spend_text?(text) = text.is_a?(String) && !text.strip.empty?

    def prompt(state)
      return (state[UNEXPLAINED] ? 'UNKNOWN' : 'not recorded') unless task_started?(state)
      return state['t3'].nil? ? 'pending' : UNAVAILABLE if state['t1'].nil?

      shown_interval(state['t0'], state['t1'])
    end

    # Once merged, a ready time nobody recorded can no longer arrive.
    def ci(state)
      return ci_span(state) unless state['t2'].nil?

      state['t3'].nil? ? 'pending' : 'not recorded'
    end

    def ci_span(state) = state['t1'].nil? ? UNAVAILABLE : shown_interval(state['t1'], state['t2'])

    def merged(state)
      return 'pending' if state['t3'].nil?

      state['t2'].nil? ? 'not recorded' : shown_interval(state['t2'], state['t3'])
    end

    # The cost line keeps UNKNOWN, which the publication check and older watchers read.
    def shown_interval(from, to) = interval(from, to).sub('UNKNOWN', UNAVAILABLE)
    def interval(from, to) = ordered_times?(from, to) ? duration(parse_time(to) - parse_time(from)) : 'UNKNOWN'

    def ordered_times?(from, to)
      started = parse_time(from)
      finished = parse_time(to)
      from != 'UNKNOWN' && to != 'UNKNOWN' && started && finished && finished >= started
    end

    def duration(seconds)
      minutes = (seconds / 60).floor
      return '<1m' if minutes < 1
      return "#{minutes}m" if minutes < 60

      clock(minutes)
    end

    def clock(minutes)
      hours, minutes = minutes.divmod(60)
      return "#{hours}h #{minutes}m" if hours < 24

      days, hours = hours.divmod(24)
      "#{days}d #{hours}h"
    end

    def stamp(value) = parse_time(value) && (value.is_a?(Time) ? iso_timestamp(value) : value)

    def parse_time(value)
      return value.utc if value.is_a?(Time)
      return unless value.is_a?(String) && value.match?(/(?:Z|[+-]\d{2}:\d{2})\z/)

      Time.iso8601(value).utc
    rescue ArgumentError
      nil
    end

    def status_starts(status)
      status.is_a?(Hash) ? Array(status['contexts']).filter_map { |row| row['createdAt'] if row.is_a?(Hash) } : []
    end

    def suite_starts(suite)
      return [] unless suite.is_a?(Hash)

      runs = Array(suite.dig('checkRuns', 'nodes')).filter_map { |run| run['startedAt'] if run.is_a?(Hash) }
      [suite['createdAt'], *runs]
    end

    def plausible_time(value) = (time = parse_time(value)) && time.year >= 2000 ? time : nil
  end
end
