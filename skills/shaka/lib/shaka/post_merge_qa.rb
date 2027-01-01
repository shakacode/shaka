# frozen_string_literal: true

require_relative 'error'
require_relative 'labels'
require_relative 'merge_approval_label'
require_relative 'merge_hold'
require_relative 'merge_target'

module Shaka
  # The policy for a flagged PR when merge.qa_timing is after_merge: no approval holds the merge, and a label
  # on the PR lets QA find it afterwards. Answers the same calls as MergeRequiredLabels. A PR recorded before
  # the team chose after_merge has no label yet, so the merge and its handoff each add a missing one.
  class PostMergeQa
    LABEL = Labels::QA_REQUIRED
    COLOR = 'E29BFF'
    DESCRIPTION = 'QA checks this change after it merges; the merge does not wait'
    NOT_FOUND = 404
    # 403: the caller may apply labels but not create them. 422: another run created it first.
    TOLERATED_CREATE_FAILURES = [403, 422].freeze

    def initialize(github)
      @github = github
    end

    def handoff(_pull) = {}
    def unapplied_labels(_pull) = []

    # The Ask handoff calls this last, before it asks a person to merge.
    def verify_current!(pull, _proof)
      label_missing!(pull)
      {}
    end

    # Merge runs its last gates in the block, then submits the snapshot this returns. The label is written first,
    # so the hold and consent reads stay the last thing before the merge.
    def verify_and_refresh!(pull, consent: nil)
      label_missing!(pull)
      yield
      @github.snapshot.tap do |fresh|
        MergeTarget.verify_same_branch!(pull, fresh)
        consent&.present!(fresh)
        consent&.confirm_event!(MergeApprovalLabel.latest_changes(@github)[MergeApprovalLabel::NAME])
      end
    end

    def label!
      ensure_repository_label
      path = "repos/#{@github.repository}/issues/#{@github.number}/labels"
      @github.api(path, method: 'POST', fields: { labels: [LABEL] }, expected: Array)
      { 'qaTiming' => 'after_merge', 'label' => LABEL }
    end

    private

    def label_missing!(pull)
      label! unless MergeHold.new([LABEL]).label(MergeHold.new.names(pull))
    end

    # A new repository label gets this color and description; an existing one keeps the maintainer's.
    def ensure_repository_label
      @github.api("repos/#{@github.repository}/labels/#{LABEL}")
    rescue Error => e
      raise unless e.http_status == NOT_FOUND

      create
    end

    def create
      fields = { name: LABEL, color: COLOR, description: DESCRIPTION }
      @github.api("repos/#{@github.repository}/labels", method: 'POST', fields:)
    rescue Error => e
      raise unless TOLERATED_CREATE_FAILURES.include?(e.http_status)
    end
  end
end
