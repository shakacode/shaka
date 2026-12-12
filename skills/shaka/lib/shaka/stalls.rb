# frozen_string_literal: true

require 'time'
require_relative 'handoff/wip_note'
require_relative 'packaged_text'

module Shaka
  # Finds open agent PRs whose owning agent went quiet, as Activity reads it, while WIP Details still says
  # the agent is working.
  class Stalls
    # Outside the shaka:reply namespace, so no `shaka reply --key` comment can be taken for an alert or the reverse.
    ALERT_MARK = '<!-- shaka:stall-alert -->'
    # Only these documented stops say the agent should still be working, or that its session ended.
    ACTIVE = %w[running interrupted].freeze
    # Documented deliberate stops: a person acts next, and the PR's label already says so.
    WAITING = ['awaiting merge approval', 'awaiting answer', 'paused'].freeze
    SETTLED = %w[none UNKNOWN].freeze
    # A WIP Details note edited out of shape: it may still be running, so the check reports it and posts nothing.
    UNREADABLE = 'unreadable_wip_details'
    # Any mention of the note, so no reshaped note is read as a removed one. A PR that only names it in
    # prose is listed for a person to check, which costs less than clearing a correct alert.
    NOTE_NAME = /#{WipDetails::SUMMARY}/i

    # The comment text for a flagged PR and for one the check no longer flags.
    module Alert
      CLEARED = '<!-- shaka:stall-cleared -->'
      CAUSES = { 'unfinished_work_recorded' => 'WIP Details lists unfinished work',
                 'interrupted' => 'the agent session was interrupted', 'unknown' => 'UNKNOWN' }.freeze

      module_function

      # Holds no elapsed time, so a later run with the same evidence renders the same text and writes nothing.
      # Holds only values the check computes: whoever last edited the description cannot write words into a
      # comment posted under the caller's account.
      def stalled(alert)
        PackagedText.render('stall-alert.md', threshold: alert['threshold_hours'], since: alert['quiet_since'],
                                              stopped: alert['stopped_because'],
                                              cause: CAUSES.fetch(alert['likely_cause']))
      end

      # The scan cannot tell which changed: the agent acted, handed the PR to a person, checks went pending,
      # or activity it cannot attribute might be the agent's.
      def cleared(now)
        "#{CLEARED}\n**Stall check:** this PR is not flagged as stalled as of #{now.utc.iso8601}."
      end
    end

    # Why the scan does not judge a PR, or nil for one it does. A fork's author writes its description, so
    # its free text never reaches an alert posted as the maintainer.
    def self.skip_reason(pull)
      return 'fork' if pull['isCrossRepository']

      unless Handoff::WipNote.value(pull['body'], 'owner')
        return pull['body'].to_s.match?(NOTE_NAME) ? UNREADABLE : 'no_wip_details'
      end

      stopped = Handoff::WipNote.value(pull['body'], 'stopped_because').to_s
      return if ACTIVE.include?(stopped)

      WAITING.include?(stopped) ? 'waiting' : 'unrecognized_stop'
    end

    def initialize(now:, quiet_hours:, check_wait_hours:, activity: Activity.new)
      @now = now
      @quiet_hours = quiet_hours
      @check_wait_hours = check_wait_hours
      @activity = activity
    end

    # Returns the report. With a poster, also hands each confirmed or settled PR its alert text, or nil, so the poster
    # can write the alert or clear one it posted earlier.
    # A Stopped because value outside the documented set is listed, never alerted on: agents write
    # free text there, and most of it names a wait for a person.
    def call(pulls, poster: nil)
      reasons = pulls.to_h { [it, self.class.skip_reason(it)] }
      errors = []
      stalled = pulls.filter_map do |pull|
        alert = check(pull) unless reasons[pull]
        post(poster, pull, alert, errors) if poster && postable?(pull, reasons[pull], alert)
        alert
      end
      summary(pulls, stalled, reasons).merge(poster ? { 'post_errors' => errors } : {})
    end

    private

    def summary(pulls, stalled, reasons)
      { 'checked_at' => @now.utc.iso8601, 'checked' => pulls.size, 'stalled' => stalled,
        'skipped' => reasons.values.compact.tally, 'unrecognized_stops' => unrecognized(reasons),
        UNREADABLE => reasons.filter_map { |pull, reason| pull['number'] if reason == UNREADABLE } }
    end

    # A confirmed stall reaches the poster with its alert. An uncertain one reaches it not at all: an inconclusive
    # scan neither posts a new alert nor clears an earlier one, and neither does a stop the check cannot read. Any
    # other PR, such as one with recent activity or without WIP Details, reaches it without an alert, so an alert
    # posted earlier is cleared; that happens when its comments show an alert marker, or when some went unread and
    # the poster's own listing must look.
    # A fork, an unreadable stop, or an unreadable note never does.
    def postable?(pull, reason, alert)
      return false if ['fork', 'unrecognized_stop', UNREADABLE].include?(reason)
      return confirmed?(alert) if alert
      return true if pull['commentsIncomplete']

      # The publisher looks only in the conversation, so a marker quoted in a review thread is not an alert.
      Array(pull.dig('comments', 'nodes')).any? do |comment|
        !comment['outsideConversation'] && comment['body'].to_s.start_with?(ALERT_MARK)
      end
    end

    def confirmed?(alert) = alert && alert['evidence_incomplete'].nil?

    # One PR's failed write must not keep the rest of the repository from its alerts.
    def post(poster, pull, alert, errors)
      poster.call(pull['number'], (Alert.stalled(alert) if confirmed?(alert)), Alert.cleared(@now))
    rescue Error => e
      errors << { 'number' => pull['number'], 'error' => e.message.gsub(/[\r\n]+/, ' ') }
    end

    def unrecognized(reasons)
      reasons.filter_map do |pull, reason|
        next unless reason == 'unrecognized_stop'

        { 'number' => pull['number'], 'stopped_because' => wip(pull, 'stopped_because') }
      end
    end

    def check(pull)
      since = @activity.since(pull)
      threshold = @activity.pending_checks?(pull) ? @check_wait_hours : @quiet_hours
      return if hours_since(since) < threshold

      # Past the threshold even counting activity the scan could not attribute, the stall is certain.
      possible = @activity.latest_possible(pull)
      certain = possible && hours_since(possible) >= threshold
      report(pull, since:, threshold:).merge('evidence_incomplete' => (@activity.hidden_reason(pull) unless certain))
    end

    def hours_since(time) = (@now - time) / 3600.0

    def report(pull, since:, threshold:)
      fields = %w[owner stopped_because state next_action unfinished_work].to_h { [it, wip(pull, it)] }
      { 'number' => pull['number'], 'url' => pull['url'], 'quiet_since' => since.utc.iso8601,
        'quiet_hours' => hours_since(since).floor(1), 'threshold_hours' => threshold,
        'likely_cause' => likely_cause(fields['stopped_because'], fields['unfinished_work']) }.merge(fields)
    end

    # Only what the note records: unfinished work it lists may be unpushed commits, files, or a stash.
    def likely_cause(stopped, unfinished)
      return stopped if stopped == 'interrupted'
      return 'unfinished_work_recorded' unless unfinished.nil? || SETTLED.include?(unfinished)

      'unknown'
    end

    def wip(pull, field) = Handoff::WipNote.value(pull['body'], field)
  end
end

require_relative 'stalls/activity'
