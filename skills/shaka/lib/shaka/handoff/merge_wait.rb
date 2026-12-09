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

    # A missing review can be an authorized waiver, which GitHub does not record.
    # The attention and merge commands check review or require the waiver when acting.
    def review_fact(snapshot)
      return unless @review && readiness_wait?

      @review.check!(snapshot)
      nil
    rescue MergeReviewEvidence::Missing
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
