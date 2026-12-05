# frozen_string_literal: true

require_relative 'assessments'
require_relative 'attention'
require_relative 'public_triage'

module Shaka
  # Later judgments affect attention, never the historical review attestation or merge policy.
  class LocalReviewAssessmentView
    def initialize(content, displayed_rounds: nil, links: nil)
      @links = links
      @history = LocalReviewAssessments.new(content)
      @rounds = displayed_rounds || content.fetch('rounds')
    end

    def attention?(id) = @history.attention?(id)

    def summary(rounds, links, total)
      outcome = LocalReviewAttention.new(rounds, links, assessments: self).visible.first
      [total, outcome, *unavailable].join("\n\n")
    end

    def status(id)
      return 'Needs decision: conflicting assessments' if @history.conflict?(id)
      return 'Evidence unavailable: assessment reference' if @history.for_finding(id).any? do |entry|
        !@history.available?(entry)
      end

      'Later assessment needs attention'
    end

    def visible(id)
      @history.for_finding(id).map do |entry|
        values = visible_values(entry.data)
        "#{literal(entry.id)} #{literal(values)} — #{literal(entry.data.fetch('rationale'))}"
      end.join(' · ')
    end

    def details
      return [] if @history.entries.empty?

      ['### Later assessments', @history.entries.map { |entry| detail(entry) }.join("\n")]
    end

    def unavailable
      @history.active.filter_map do |entry|
        next if @history.available?(entry)

        "**Assessment reference unavailable:** #{literal(entry.id)} refers to #{literal(entry.finding)}; " \
          'recover or correct its finding/recommendation mapping.'
      end
    end

    def triage_history
      lines = @rounds.flat_map do |round|
        LocalReviewPublicTriage.changes(LocalReviewBundle.earlier_findings(round), round.fetch('findings', []))
                               .map { |old, new| triage_change(round, old, new) }
      end
      lines.empty? ? [] : ['### Triage changes', lines.join("\n")]
    end

    def triage_attribution
      lines = @rounds.flat_map do |round|
        round.fetch('findings', []).filter_map do |finding|
          next unless finding['by']

          actor_line(round, finding)
        end
      end
      lines.empty? ? [] : ['### Triage attribution', *lines]
    end

    private

    def visible_values(data)
      values = data.slice('problem', 'remedy', 'implementation', 'attention')
                   .map { |key, value| "#{key}: #{value}" }
      action = data['action']
      values << "action: #{action.fetch('taken')}" if action
      values << "action attribution: #{action['attribution']}" if action&.key?('attribution')
      values.join(', ')
    end

    # One line per superseded record: what it said, when, and what replaced it.
    def triage_change(round, old, new)
      head = round.fetch('head')
      commit = @links ? @links.commit(head) : head[0, 7]
      "- #{literal(old.fetch('id'))} · #{literal(round.fetch('reviewer'))} · #{commit}#{recorded(old)}: " \
        "#{differences(old, new)}"
    end

    def recorded(old)
      values = [old['recorded_at'], old['by']].compact.map { |value| shown(value) }
      values.empty? ? '' : " · was recorded #{values.join(' by ')}"
    end

    def differences(old, new)
      return "disposition: #{shown(old['disposition'])} → absent from the next triage" unless new

      LocalReviewPublicTriage::CHANGEABLE.filter_map do |key|
        "#{key}: #{shown(old[key])} → #{shown(new[key])}" unless old[key] == new[key]
      end.join('; ')
    end

    def actor_line(round, finding)
      by = finding['by']
      LocalReviewAssessment.actor!(by) if by
      actor = by ? "#{by.fetch('name')} (#{by.fetch('role')})" : 'UNKNOWN'
      "- #{literal(finding.fetch('id'))} · #{literal(round.fetch('reviewer'))}: " \
        "triaged by #{literal(actor)} at #{literal(finding.fetch('recorded_at', 'UNKNOWN'))}"
    end

    def detail(entry)
      state = @history.active.include?(entry) ? 'current' : 'superseded'
      state += '; reference unavailable' unless @history.historically_available?(entry)
      # Every recorded field stays, as literal text that Markdown cannot act on.
      values = entry.data.map { |key, value| "#{key}: #{LocalReviewPublicTriage.text(value)}" }.join('; ')
      "- #{literal(entry.id)} · #{state}: #{literal(values)}"
    end

    def shown(value) = literal(LocalReviewPublicTriage.text(value))

    # Encode punctuation before GFM can treat it as links, images, or emphasis inside inline HTML.
    def literal(value)
      text = value.to_s.gsub(/[^\p{Alnum} ]/) { |character| "&##{character.ord};" }
      "<code>#{text}</code>"
    end
  end
end
