# frozen_string_literal: true

require 'time'
require_relative 'handoff/wip_note'
require_relative 'packaged_text'
require_relative 'publication/agent_post'

module Shaka
  # Finds open agent PRs whose owning agent went quiet. The clock reads GitHub's timestamps, never the
  # agent's own Last observed activity cell, whose time zone is free text: the last description edit, the
  # head commit, and Shaka-marked comments from the owner, organization members, and collaborators.
  # Bots, and comments from anyone else, do not reset it.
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
    # Agents post under a maintainer's login, so a marked comment from anyone else cannot count as activity.
    # MEMBER means a member of the owning organization, which may hold only read access.
    WRITERS = %w[OWNER MEMBER COLLABORATOR].freeze
    SHAKA_OPENING = /\A(?:<!-- shaka:|#{AgentPost::IDENTITY})/

    # The comment text for a flagged PR and for one the check no longer flags.
    module Alert
      CLEARED = '<!-- shaka:stall-cleared -->'
      CAUSES = { 'unfinished_work_recorded' => 'WIP Details lists unfinished work',
                 'interrupted' => 'the agent session was interrupted', 'unknown' => 'UNKNOWN' }.freeze

      module_function

      # Holds no elapsed time, so a later run with the same evidence renders the same text and writes nothing.
      def stalled(alert)
        PackagedText.render('stall-alert.md', threshold: alert['threshold_hours'], since: alert['quiet_since'],
                                              stopped: alert['stopped_because'], state: alert['state'],
                                              cause: cause(alert), next_action: alert['next_action'])
      end

      # The scan cannot tell which changed: the agent acted, handed the PR to a person, or checks went pending.
      def cleared(now)
        "#{CLEARED}\n**Stall check:** this PR is no longer flagged as of #{now.utc.iso8601}."
      end

      def cause(alert)
        text = CAUSES.fetch(alert['likely_cause'])
        alert['likely_cause'] == 'unfinished_work_recorded' ? "#{text}: #{alert['unfinished_work']}" : text
      end
    end

    def initialize(now:, quiet_hours:, check_wait_hours:)
      @now = now
      @quiet_hours = quiet_hours
      @check_wait_hours = check_wait_hours
    end

    # Returns the report. With a poster, also hands each readable PR its alert text, or nil, so the poster
    # can write the alert or clear one it posted earlier.
    # A Stopped because value outside the documented set is listed, never alerted on: agents write
    # free text there, and most of it names a wait for a person.
    def call(pulls, poster: nil)
      reasons = pulls.to_h { [it, skip_reason(it)] }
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
        'skipped' => reasons.values.compact.tally, 'unrecognized_stops' => unrecognized(reasons) }
    end

    # Missing evidence can only hide activity, so it can make a PR look stalled but never active: it
    # withholds a new alert and never a clearance. A PR that is not flagged reaches the poster only when
    # its comments may hold an alert the poster owns.
    def postable?(pull, reason, alert)
      return false if UNREAD.include?(reason)
      return alert['evidence_incomplete'].nil? if alert

      truncated?(pull) || comments(pull).any? { it['body'].to_s.start_with?(ALERT_MARK) }
    end

    # One PR's failed write must not keep the rest of the repository from its alerts.
    def post(poster, pull, alert, errors)
      poster.call(pull['number'], alert && Alert.stalled(alert), Alert.cleared(@now))
    rescue Error => e
      errors << { 'number' => pull['number'], 'error' => e.message.gsub(/[\r\n]+/, ' ') }
    end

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
      since = last_activity(pull)
      threshold = pending_checks?(pull) ? @check_wait_hours : @quiet_hours
      quiet = (@now - since) / 3600.0
      return if quiet < threshold

      report(pull, since:, quiet:, threshold:)
    end

    def report(pull, since:, quiet:, threshold:)
      fields = %w[owner stopped_because state next_action unfinished_work].to_h { [it, wip(pull, it)] }
      { 'number' => pull['number'], 'url' => pull['url'], 'quiet_since' => since.utc.iso8601,
        'quiet_hours' => quiet.floor(1), 'threshold_hours' => threshold,
        'likely_cause' => likely_cause(fields['stopped_because'], fields['unfinished_work']),
        'evidence_incomplete' => incomplete(pull) }.merge(fields)
    end

    def incomplete(pull)
      return 'comment_history_truncated' if truncated?(pull)

      'bot_edited_description' if bot?(pull['editor'])
    end

    # Only what the note records: unfinished work it lists may be unpushed commits, files, or a stash.
    def likely_cause(stopped, unfinished)
      return stopped if stopped == 'interrupted'
      return 'unfinished_work_recorded' unless SETTLED.include?(unfinished.to_s)

      'unknown'
    end

    def last_activity(pull)
      times = [description_time(pull), head_commit(pull)&.dig('committedDate')]
      times += comments(pull).select { agent_comment?(it) }.map { it['lastEditedAt'] || it['createdAt'] }
      times.compact.map { Time.iso8601(it) }.max
    end

    # A bot that rewrites the body, such as a summary bot, would otherwise keep a stalled PR looking busy.
    # GitHub names only the last editor, so a bot's edit hides the agent's last edit: the description then
    # counts from creation, and the report marks the evidence incomplete.
    def description_time(pull)
      bot?(pull['editor']) ? pull['createdAt'] : pull['lastEditedAt'] || pull['createdAt']
    end

    # Only Shaka's own formats count: its identity line or a hidden shaka: marker, not another tool's marker.
    def agent_comment?(comment)
      body = comment['body'].to_s.lstrip
      WRITERS.include?(comment['authorAssociation']) && !bot?(comment['author']) &&
        body.match?(SHAKA_OPENING) && !body.start_with?(ALERT_MARK)
    end

    def bot?(actor) = actor.is_a?(Hash) && (actor['__typename'] == 'Bot' || AgentPost.bot?(actor['login']))

    # The scan reads the latest comments only, so an older agent comment cannot move the clock.
    def truncated?(pull) = pull.dig('comments', 'totalCount').to_i > comments(pull).size

    def pending_checks?(pull) = PENDING_CHECKS.include?(head_commit(pull)&.dig('statusCheckRollup', 'state'))

    def head_commit(pull) = pull.dig('commits', 'nodes', 0, 'commit')

    def comments(pull) = Array(pull.dig('comments', 'nodes'))

    def wip(pull, field) = Handoff::WipNote.value(pull['body'], field)
  end
end
