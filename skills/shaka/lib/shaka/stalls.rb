# frozen_string_literal: true

require 'time'
require_relative 'handoff/wip_note'
require_relative 'packaged_text'
require_relative 'publication/agent_post'

module Shaka
  # Finds open agent PRs whose owning agent went quiet. The clock reads only GitHub's timestamps for the
  # agent's own activity: a WIP Details edit, the head commit, or a Shaka-marked comment from a person's
  # login. People's and bots' comments do not reset it, and the agent's own Last observed activity cell
  # is not read, because the agent writes it and its time zone is free text.
  class Stalls
    ALERT_KEY = 'stall-alert'
    ALERT_MARK = "<!-- shaka:reply:#{ALERT_KEY} -->".freeze
    # Only these documented stops say the agent should still be working, or that its session ended.
    ACTIVE = %w[running interrupted].freeze
    # Documented deliberate stops: a person acts next, and the PR's label already says so.
    WAITING = ['awaiting merge approval', 'awaiting answer', 'paused'].freeze
    # Notes the scanner cannot judge, so it neither checks nor posts on them.
    UNREAD = %w[fork no_wip_details].freeze
    PENDING_CHECKS = %w[PENDING EXPECTED].freeze
    SETTLED = %w[none UNKNOWN].freeze

    # The comment text for a flagged PR and for one that recovered.
    module Alert
      CLEARED = '<!-- shaka:stall-cleared -->'
      CAUSES = { 'unpushed_local_work' => 'unpushed local work',
                 'interrupted' => 'the agent session was interrupted', 'unknown' => 'UNKNOWN' }.freeze

      module_function

      def stalled(alert, now)
        PackagedText.render('stall-alert.md', quiet: alert['quiet_hours'], threshold: alert['threshold_hours'],
                                              since: alert['quiet_since'], stopped: alert['stopped_because'],
                                              state: alert['state'], cause: cause(alert),
                                              next_action: alert['next_action'], checked: now.utc.iso8601)
      end

      def cleared(now)
        "#{CLEARED}\n**Stall check:** the agent is active again, so this PR is no longer stalled " \
          "as of #{now.utc.iso8601}."
      end

      def cause(alert)
        text = CAUSES.fetch(alert['likely_cause'])
        alert['likely_cause'] == 'unpushed_local_work' ? "#{text} (#{alert['unfinished_work']})" : text
      end
    end

    def initialize(now:, quiet_hours:, check_wait_hours:)
      @now = now
      @quiet_hours = quiet_hours
      @check_wait_hours = check_wait_hours
    end

    # Returns the report; with a poster, also writes or clears each PR's one alert comment.
    # A Stopped because value outside the documented set is listed, never alerted on: agents write
    # free text there, and most of it names a wait for a person.
    def call(pulls, poster: nil)
      reasons = pulls.to_h { [it, skip_reason(it)] }
      stalled = pulls.filter_map do |pull|
        alert = check(pull) unless reasons[pull]
        post(poster, pull, alert) unless UNREAD.include?(reasons[pull])
        alert
      end
      { 'checked_at' => @now.utc.iso8601, 'checked' => pulls.size, 'stalled' => stalled,
        'skipped' => reasons.values.compact.tally, 'unrecognized_stops' => unrecognized(reasons) }
    end

    private

    # A fork's author writes its description, so its free text never reaches an alert posted as the maintainer.
    def skip_reason(pull)
      return 'fork' if pull['isCrossRepository']

      return 'no_wip_details' unless Handoff::WipNote.value(pull['body'], 'owner')

      stopped = wip(pull, 'stopped_because').to_s
      return if ACTIVE.include?(stopped)

      WAITING.include?(stopped) ? 'waiting' : 'unrecognized_stop'
    end

    def unrecognized(reasons)
      reasons.filter_map do |pull, reason|
        next unless reason == 'unrecognized_stop'

        { 'number' => pull['number'], 'stopped_because' => wip(pull, 'stopped_because') }
      end
    end

    def check(pull)
      stopped = wip(pull, 'stopped_because').to_s
      since = last_activity(pull)
      threshold = pending_checks?(pull) ? @check_wait_hours : @quiet_hours
      quiet = (@now - since) / 3600.0
      return if quiet < threshold

      report(pull, stopped, since:, quiet:, threshold:)
    end

    def report(pull, stopped, since:, quiet:, threshold:)
      fields = %w[owner state next_action unfinished_work].to_h { [it, wip(pull, it)] }
      { 'number' => pull['number'], 'url' => pull['url'], 'stopped_because' => stopped,
        'quiet_since' => since.utc.iso8601, 'quiet_hours' => quiet.floor(1), 'threshold_hours' => threshold,
        'likely_cause' => likely_cause(stopped, fields['unfinished_work']) }.merge(fields)
    end

    # Only what the WIP fields prove: a running agent that lists unfinished work never pushed it.
    def likely_cause(stopped, unfinished)
      return stopped if stopped == 'interrupted'
      return 'unpushed_local_work' if stopped == 'running' && !SETTLED.include?(unfinished.to_s)

      'unknown'
    end

    def post(poster, pull, alert)
      return unless poster

      if alert
        poster.call(pull['number'], Alert.stalled(alert, @now))
      elsif (previous = alert_comment(pull)) && !previous['body'].include?(Alert::CLEARED)
        poster.call(pull['number'], Alert.cleared(@now))
      end
    end

    def last_activity(pull)
      times = [pull['lastEditedAt'] || pull['createdAt'], head_commit(pull)&.dig('committedDate')]
      times += comments(pull).select { agent_comment?(it) }.map { it['lastEditedAt'] || it['createdAt'] }
      times.compact.map { Time.iso8601(it) }.max
    end

    def agent_comment?(comment)
      body = comment['body'].to_s
      !AgentPost.bot?(comment.dig('author', 'login')) && AgentPost.marked?(body) && !body.start_with?(ALERT_MARK)
    end

    def alert_comment(pull) = comments(pull).find { it['body'].to_s.start_with?(ALERT_MARK) }

    def pending_checks?(pull) = PENDING_CHECKS.include?(head_commit(pull)&.dig('statusCheckRollup', 'state'))

    def head_commit(pull) = pull.dig('commits', 'nodes', 0, 'commit')

    def comments(pull) = Array(pull.dig('comments', 'nodes'))

    def wip(pull, field) = Handoff::WipNote.value(pull['body'], field)
  end
end
