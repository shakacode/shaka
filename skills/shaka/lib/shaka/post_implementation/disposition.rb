# frozen_string_literal: true

require_relative '../post_implementation_report'
require_relative 'publication'

module Shaka
  # The task owner's shipping recommendation, separate from the reviewer's verification.
  module PostImplementationDisposition
    RECOMMENDATIONS = PostImplementationReport::RECOMMENDATIONS
    OVERRULABLE = 'Simplify/reframe'

    module_function

    def read(content, head:, report:)
      validate(content, head:)
      accepted = accepted_concerns(content, report)
      overruled = overruled_verdict(content, report, accepted)
      ensure_mergeable!(content, report, accepted, overruled)
      awaiting!(content, report)

      result = content.slice('head', 'recommendation', 'reason', 'next_action')
                      .merge('accepted_concerns' => accepted)
      overruled ? result.merge('overruled_verdict' => overruled) : result
    end

    def ensure_mergeable!(content, report, accepted, overruled)
      return unless merge?(content)

      effective = report.merge('concerns' => unresolved(report, accepted))
      effective['conclusion'] = 'Proceed' if overruled
      return if PostImplementationReport.ready?(effective)

      raise Error, 'Merge disposition cannot override a blocking conclusion or unresolved concerns'
    end

    # Records a maintainer overrule for Simplify/reframe only, once every listed concern is accepted.
    def overruled_verdict(content, report, accepted)
      return unless content.key?('overruled_verdict')

      decision = content['overruled_verdict']

      unless report.fetch('conclusion') == OVERRULABLE
        raise Error, "PR disposition overruled_verdict applies only to a #{OVERRULABLE} verdict"
      end
      raise Error, 'PR disposition overruled_verdict must be a one-line decision without < or `' unless
        plain_decision?(decision)
      raise Error, 'PR disposition overruled_verdict requires every listed concern to be accepted' unless
        unresolved(report, accepted).empty?

      decision
    end

    # Checks that each acceptance names one listed concern and records a decision, not who decided.
    def accepted_concerns(content, report)
      entries = content.fetch('accepted_concerns', [])
      raise Error, 'PR disposition accepted_concerns needs each concern and a one-line decision without < or `' unless
        entries.is_a?(Array) && entries.all? { |entry| acceptance?(entry) }

      listed_once!(entries.map { |entry| entry['concern'] }, report)
      entries.map { |entry| entry.slice('concern', 'decision') }
    end

    def listed_once!(names, report)
      raise Error, 'PR disposition accepts a concern the checkpoint report does not list, or lists one twice' unless
        names.uniq == names && (names - report.fetch('concerns')).empty?
    end

    def acceptance?(entry)
      entry.is_a?(Hash) && PostImplementationReport.text?(entry['concern']) && plain_decision?(entry['decision'])
    end

    # One plain line, so a decision cannot hide or imitate the rest of the published comment.
    def plain_decision?(value) = PostImplementationReport.text?(value) && !value.match?(/[\r\n<`]/)

    # The owner may wait on a question the reviewer never raised, and the waiting banner makes the description
    # list it. A Do not merge verdict leaves no merge for that decision to unlock.
    def awaiting!(content, report)
      return unless awaiting?(content) && report.fetch('conclusion') == 'Do not merge'

      raise Error, "#{PostImplementationReport::AWAITING_DECISION} cannot override a Do not merge verdict; " \
                   'use another recommendation'
    end

    def awaiting?(content) = content['recommendation'] == PostImplementationReport::AWAITING_DECISION

    def unresolved(report, accepted) = report.fetch('concerns') - accepted.map { |entry| entry['concern'] }

    def validate(content, head:)
      raise Error, 'PR disposition must be an object for the verified head' unless
        content.is_a?(Hash) && content['head'] == head
      raise Error, 'PR disposition has an invalid recommendation' unless
        RECOMMENDATIONS.include?(content['recommendation'])

      text_fields!(content)
    end

    # Merge already says what happens next, so its next_action is optional; any other value needs one.
    def text_fields!(content)
      %w[reason next_action].each do |key|
        next if key == 'next_action' && merge?(content) && content[key].nil?

        raise Error, "PR disposition #{key} must be non-empty text" unless
          PostImplementationReport.text?(content[key])
      end
    end

    def merge?(content) = content['recommendation'] == 'Merge'
  end

  # Publishes an owner decision through the existing checkpoint and readiness attestation.
  class PostImplementationDispositionPublication < PostImplementationPublication
    private

    def completed_body
      report = @report = PostImplementationReport.read(@result.fetch('report'), head: @head)
      disposition = @owner = PostImplementationDisposition.read(@result['disposition'], head: @head, report:)
      @state = PostImplementationDisposition.merge?(disposition) ? 'ready' : 'blocked'
      @summary = disposition.fetch('reason')
      verification = report.fetch('summary', report.fetch('reasons').first)
      ["## Recommendation: #{disposition.fetch('recommendation')}", @summary, *next_line(disposition),
       evidence_lines(report, disposition), checks(report),
       supporting_analysis(report, verification, lead: "Reviewer summary: #{verification}")].join("\n\n")
    end

    def next_line(disposition)
      disposition['next_action'] ? ["**Next:** #{disposition['next_action']}"] : []
    end

    # The owner's reason leads, so the visible verdict states only the conclusion and any open concerns.
    # The hidden disposition line, rendered above the attestation, lets a description read this recommendation.
    def evidence_lines(report, disposition)
      accepted = disposition.fetch('accepted_concerns')
      @disposition_line = PostImplementationEvidence.disposition(disposition.fetch('recommendation'))
      open = report.merge('concerns' => PostImplementationDisposition.unresolved(report, accepted))
      [verdict(open, nil), *overruled_section(disposition['overruled_verdict']), *accepted_section(accepted)]
        .join("\n\n")
    end

    def overruled_section(decision)
      return [] unless decision

      ['**Verdict recorded as overruled by the maintainer:** ' \
       "#{decision} (Ruby checked that a decision is recorded, not who made it.)"]
    end

    def accepted_section(accepted)
      return [] if accepted.empty?

      items = accepted.map { |entry| "- #{entry['concern']} — Decision: #{entry['decision']}" }
      ['**Concerns recorded as accepted by the maintainer:** ' \
       "Ruby checked that each records a decision, not who made it.\n\n#{items.join("\n")}"]
    end

    def incomplete_body
      raise Error, 'PR disposition requires completed verification; publish the execution result first'
    end
  end
end
