# frozen_string_literal: true

require 'time'
require_relative '../error'
require_relative 'agent_time'
require_relative 'measured_steps'
require_relative 'run_summary'
require_relative 'timeline_steps'
require_relative 'timing_bars'
require_relative 'timing_stretches'
require_relative 'task_timing'
require_relative 'time_zone'

module Shaka
  # Renders the time between checkpoints, how long each checkpoint waited on a person, and the
  # measured steps, such as validation runs, that the pull request's sessions recorded.
  class TimingsDetails
    SUMMARY = 'Timings'
    UNAVAILABLE = 'GitHub did not supply the timeline; the next update tries again.'
    OPEN = ['still waiting', 'this update'].freeze
    GUIDE = '[Understand the timings](https://shaka.shakacode.com/docs/reference/timings).'
    LEGEND = 'Times are %s wall-clock time. A wait runs from when an attention label goes on until it ' \
             'comes off or the pull request merges or closes.'
    MAX_ROWS = MeasuredSteps::MAX_ROWS
    LINK = 'timings_comment'

    # Only the helper's timeline names the timings comment, so supplied content cannot add or keep the link,
    # even when an older installed helper renders through these files.
    def self.linked(content, timeline)
      url = timeline.is_a?(Hash) ? timeline[LINK] : nil
      url ? content.merge(LINK => url) : content.except(LINK)
    end

    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && item['summary'].to_s.strip.match?(/\Atimings\b/i) }

      raise Error, 'Publication timings are read from the pull request timeline, not supplied as a details item.'
    end

    # With a timings comment, the description keeps only the link and the hidden lines; the comment shows the rest.
    def self.for(timeline, time_zone = nil, comment: nil)
      timeline ? [new(timeline, time_zone:).detail(comment)] : []
    end

    # The timings comment's text: the section's summary as its heading, then what the description used to fold. With
    # no time split, such as when GitHub supplied no timeline, there is no comment and the description keeps it all.
    def self.comment(timeline, time_zone = nil)
      return unless timeline

      details = new(timeline, time_zone:)
      line = details.time_line or return
      ["## #{details.summary}", line, *details.visible_parts].join("\n\n")
    end

    # The helper sets rendered_at so the description and its timings comment count up to the same moment.
    def initialize(timeline, now: nil, time_zone: nil)
      @timeline = timeline
      @now = (now || (timeline['rendered_at'] if timeline.is_a?(Hash)) || Time.now).utc
      @zone = TimeZone.renderable(time_zone)
    end

    def detail(comment = nil)
      steps = Array(@timeline['steps'])
      dropped = @timeline.fetch('dropped_steps', 0)
      # The hidden line lets the next update, from any session, keep these steps.
      sessions = Array(@timeline['agent_time'])
      shown = comment ? ["Read every timing in [the timings comment](#{comment})."] : visible_parts
      parts = [*shown, TimelineSteps.hidden(steps, dropped), TaskTiming.hidden(@timeline), AgentTime.hidden(sessions)]
      { 'summary' => comment ? "#{SUMMARY} · in the timings comment" : summary, 'body' => parts.compact.join("\n\n") }
    end

    def visible_parts = visible(Array(@timeline['steps']), @timeline.fetch('dropped_steps', 0))

    def summary = "#{SUMMARY} · #{timeline_gap ? 'timeline unavailable' : totals(timing_rows)}"

    # One line saying what the task waited on, or nil when GitHub supplied no timeline.
    def time_line(link = nil)
      return if timeline_gap || timing_rows.empty?

      TimeSplit.line(timing_rows, @timeline, link)
    end

    private

    def visible(steps, dropped)
      # The reason can quote gh output, so it stays out of the public body.
      unavailable = timeline_gap
      chart = bars(steps, unavailable)
      [*(unavailable ? [unavailable, chart] : stretches(chart)), TaskTiming.summary(@timeline, @zone),
       *MeasuredSteps.new(@zone).parts(steps, dropped, charted: !chart.nil?),
       AgentTime.summary(Array(@timeline['agent_time'])), (GUIDE unless unavailable)]
    end

    def timeline_gap
      return UNAVAILABLE if @timeline.key?('unavailable')

      'GitHub did not supply the merge time.' if @timeline['merged_pr'] && !@timeline['merged']
    end

    def timing_rows = @timing_rows ||= TimingStretches.new(@timeline, @now).rows

    def stretches(chart)
      rows = timing_rows
      ["**Totals:** #{totals(rows)}", chart, table(rows.last(MAX_ROWS)), omitted(rows), format(LEGEND, @zone)]
    end

    # The bars are a convenience, so any failure to draw them leaves the full tables in place.
    def bars(steps, unavailable)
      draw_bars(unavailable ? [] : timing_rows, steps)
    rescue StandardError
      nil
    end

    def draw_bars(rows, steps) = TimingBars.new(rows, steps, @zone).render

    def totals(rows)
      waited = rows.select { |row| row[:wait] }
      parts = ["#{duration(total(rows.reject { |row| row[:wait] }))} between checkpoints"]
      parts << "#{duration(total(waited))} waiting on a person in #{count(waited.size)}" unless waited.empty?
      parts.join(' · ')
    end

    def omitted(rows)
      return if rows.size <= MAX_ROWS

      "Showing the latest #{MAX_ROWS} of #{rows.size} stretches; the totals include all of them."
    end

    def count(waits) = waits == 1 ? '1 wait' : "#{waits} waits"
    def total(rows) = rows.sum { |row| row[:to] - row[:from] }

    def table(rows)
      lines = ['| Stretch | From | To | Time |', '| --- | --- | --- | ---: |']
      lines.concat(rows.map { |row| "| #{[row[:name], clock(row[:from]), to_cell(row), length(row)].join(' | ')} |" })
      lines.join("\n")
    end

    def to_cell(row) = row[:ending] ? "#{clock(row[:to])} (#{row[:ending]})" : clock(row[:to])
    # A stretch still running when this update rendered keeps growing until the next one.
    def length(row) = "#{duration(row[:to] - row[:from])}#{' so far' if OPEN.include?(row[:ending])}"
    def clock(time) = TimeZone.strftime(time, @zone, '%Y-%m-%d %H:%M')

    def duration(seconds) = RunSummary.elapsed(seconds)

    # Splits a pull request's time by what it waited on: local checks, a person, or the agent itself. The
    # sessions report waits on a person's answers only as totals, so that share is marked as an estimate.
    module TimeSplit
      module_function

      def line(rows, timeline, link)
        from = rows.map { it[:from] }.min
        total = rows.map { it[:to] }.max - from
        return unless total.positive?

        parts = parts(rows, timeline, from, total).map { |name, sec, about| part(name, sec, about, total, link) }
        # Short sentences, so a repository's prose limits never refuse this generated line. The linked description
        # gives only the shares; the comment adds each duration.
        ["**Time:** #{RunSummary.elapsed(total)}.", *parts, ("[Timings](#{link})" if link)].compact.join(' ')
      end

      # A check that runs while a label marks a wait counts as checks, as the timeline chart draws it.
      def parts(rows, timeline, from, total)
        steps = spans(Array(timeline['steps']), from, from + total)
        checks = covered(steps)
        asked = asked(timeline)
        person = [covered(steps + waits(rows)) - checks + asked, total - checks].min
        [['Local checks', checks, ''], ['Waiting on a person', person, asked.positive? ? '~' : ''],
         ['Agent', total - checks - person, '~']]
      end

      # Waits a label marked, such as for an answer or merge approval.
      def waits(rows) = rows.select { it[:wait] }.map { [it[:from], it[:to]] }

      # The agent sessions' waits for a person in chat, on questions and between turns, reported only as totals.
      def asked(timeline)
        Array(timeline['agent_time']).sum { it['waiting_ms'].to_i + it['between_turns_ms'].to_i } / 1000.0
      end

      def part(name, seconds, about, total, brief)
        share = seconds / total < 0.005 ? '<1%' : "#{(seconds / total * 100).round}%"
        return "#{name} #{about unless share.start_with?('<')}#{share}." if brief

        # The estimate marker goes on the duration, or on the share when the duration reads <1m.
        elapsed = RunSummary.elapsed(seconds)
        return "#{name} #{about}#{elapsed} (#{share})." unless elapsed.start_with?('<')

        "#{name} #{elapsed} (#{about unless share.start_with?('<')}#{share})."
      end

      # Validation, local review and checkpoint runs inside the pull request's time.
      def spans(steps, from, to)
        steps.filter_map do |step|
          start = Time.iso8601(step['at'].to_s)
          span = [[start, from].max, [start + (step['duration_ms'].to_i / 1000.0), to].min]
          span if span.last > span.first
        rescue ArgumentError
          nil
        end
      end

      # Time any span covers, counting overlaps once.
      def covered(spans)
        merged = spans.sort.each_with_object([]) do |(a, b), out|
          out.any? && a <= out.last[1] ? out.last[1] = [out.last[1], b].max : out << [a, b]
        end
        merged.sum { |a, b| b - a }
      end
    end
  end
end
