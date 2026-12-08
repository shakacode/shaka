# frozen_string_literal: true

require_relative '../merge_description_gate'
require_relative '../merge_wait_review'

module Shaka
  # Reports what a PR labeled as waiting for QA or merge approval still lacks.
  module HandoffMergeWait
    private

    def readiness_wait? = merge_requested? || qa_requested?

    # GitHub cannot merge a draft, so a person sent to merge one finds no button.
    def draft_fact(snapshot)
      return if snapshot['isDraft'] == false || !readiness_wait?

      label = merge_requested? ? Attention::LABELS.fetch('merge') : Attention::QA_LABEL
      owe('draft', "#{label} is set on a draft; mark the PR ready for review, or remove the label.")
    end

    def description_blockers_fact
      return unless merge_requested?

      body = pull['body']
      warning = MergeDescriptionGate.warning_blocker(body)
      decisions = MergeDescriptionGate.decisions_blocker(body)
      label = decisions == MergeDescriptionGate::MALFORMED_REGION ? 'malformed description' : 'open decisions'
      facts = [warning && owe('merge warning', warning), decisions && owe(label, decisions)].compact
      facts.join(' · ') unless facts.empty?
    end

    # Agent work with findings open is not a merge wait. No review may be a stated skip, which GitHub
    # cannot show, so that is reported rather than owed; `attention --state merge` asked for the reason.
    def review_fact(snapshot)
      return unless @review && readiness_wait?

      @review.check!(snapshot)
      nil
    rescue MergeReviewEvidence::Missing => e
      return owe('local review owed', e.message) if qa_requested?

      note('no local review', "No published local review covers #{snapshot['headRefOid']}; unless review was " \
                              'skipped on purpose, remove the label and publish it.')
    rescue Error => e
      owe('local review owed', e.message)
    end

    def checkpoint_fact(live)
      return unless @checkpoint && readiness_wait?

      @checkpoint.call(live)
      "checkpoint #{live[0, Handoff::SHORT]}"
    rescue Error => e
      owe('checkpoint owed', e.message)
    end
  end
end
