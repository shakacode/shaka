# frozen_string_literal: true

require_relative 'merge_approval_label'
require_relative 'merge_target'

module Shaka
  # The last reads before a flagged PR merges, shared by both QA timings. Each policy supplies before_gates!,
  # what it does before the final gates, and after_gates!, the newest label changes it read after them.
  module QaFinalReads
    def timing = 'before_merge'

    # Runs before the Ask handoff's last checks; only post-merge QA has a label to add.
    def label_missing!(_pull) = nil

    # The block runs the final gates. Merge then submits the snapshot this returns.
    def verify_and_refresh!(pull, consent: nil)
      proof = before_gates!(pull)
      yield
      fresh = @github.snapshot
      MergeTarget.verify_same_branch!(pull, fresh)
      changes = after_gates!(fresh, proof, consent)
      consent&.present!(fresh)
      consent&.confirm_event!(changes[MergeApprovalLabel::NAME])
      fresh
    end
  end
end
