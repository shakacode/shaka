# frozen_string_literal: true

require_relative 'error'
require_relative 'merge_target'
require_relative 'merge_submission'
require_relative 'ci_review_wait'
require_relative 'required_checks'
require_relative 'merge_review_evidence'
require_relative 'merge_wait_review'
require_relative 'merge_required_checks'
require_relative 'merge_limits'
require_relative 'auto_merged_label'
require_relative 'merge_walkthrough'
require_relative 'merge_approval_label'

module Shaka
  # Applies native GitHub gates; the calling skill must establish merge authority.
  class Merge
    include MergeRequiredChecks

    # The head a user told the agent to merge although no required check gates it, the
    # MergeRiskGate that sends PRs above merge.auto_merge_max_risk back to the user, the MergeHold
    # that stops a merge, whether the agent merges under Auto, where every head check must pass
    # and the merge is labeled, and the MergeBaseFailures Auto may merge past.
    attr_writer :empty_checks_confirmed_head, :risk_gate, :hold, :required_label_policy, :auto, :base_failures
    # The WalkthroughDue that says whether this PR owes a walkthrough when none is named.
    # The MergeApprovalLabel that stands for the Auto choice under Ask, or nil when the user chose.
    attr_writer :walkthrough_due, :label_approval

    # `review` takes MergeReviewEvidence's technical settings and final product checkpoint.
    def initialize(github, ci_review_wait: nil, seam_wait: nil, review: {}, seam_required_checks: nil)
      @github = github
      @seam_required_checks = seam_required_checks
      @ci_review_wait = CiReviewWait.effective(seam: seam_wait, override: ci_review_wait)
      @review_evidence = MergeReviewEvidence.new(github, **review)
      @submission = MergeSubmission.new(github)
    end

    # `squash_message` is a SquashMessage, or nil for the repository's squash default.
    def call(head:, base:, walkthrough: nil, limits: MergeLimits.new, squash_message: nil)
      @target = MergeTarget.required!(head, base, limits, @risk_gate, @hold)
      initial = approved_snapshot
      @submission.message = squash_message
      @head = head
      verify_snapshot(initial, head, @target)
      gate = verify_gate
      evidence = verify_reviews(head, base, walkthrough, gate).merge(excused_checks(gate, head))
      merged = submit(initial, head)
      AutoMergedLabel.new(@github, enabled: @auto).mark(merged).merge(evidence, base_failure_evidence)
    end

    private

    # The label chooses Auto and exempts nothing: the caller pairs it with --auto, whose gates all apply. It is
    # read before them and again for submission; the PR is then read afresh, so every later gate, the hold
    # included, sees what changed during those reads. GitHub cannot tie the merge to the label, so a change
    # after that read is not seen. A PR queued at the first read passed the label when it was enqueued.
    def approved_snapshot(initial = nil)
      pull = @github.snapshot
      return pull if @label_approval.nil? || (initial || pull)['isInMergeQueue']

      @approval = @label_approval.verify!(pull)
      @github.snapshot.tap { |fresh| @label_approval.present!(fresh) }
    end

    def submit(initial, head)
      return reconcile_queued_replay(initial, approved_snapshot(initial), head) if initial['isInMergeQueue']

      @submission.call(head, queue: initial.fetch('isMergeQueueEnabled')) do
        current = @required_label_policy ? @github.snapshot : approved_snapshot(initial)
        @review_evidence.final_check(head)
        # Under Auto no person looked at the findings, so open ones stop it however late they were published.
        MergeWaitReview.new(@github).refuse_open_findings! if @auto
        submission_snapshot(initial, (@required_label_policy ? approved_snapshot(initial) : current), head)
      end.merge({ 'merge_approval' => @approval }.compact)
    end

    def submission_snapshot(initial, current, head)
      required_labels = @required_label_policy&.call(current)
      current = required_labels.verify_and_refresh!(current, consent: @label_approval) if required_labels
      verify_snapshot(current, head)
      @target.unchanged!(initial, current, @github)
      # A check can change during label lookup, and UNSTABLE can hide an Auto failure.
      verify_gate if required_labels || (@auto && (@base_failures || @label_approval))
      current
    end

    # The walkthrough explains the change; the attestation records that a separate review ran.
    # GitHub cannot catch a seam-declared check that fails while these are read, so they are read again.
    def verify_reviews(head, base, walkthrough, gate)
      MergeWalkthrough.new(@github, @walkthrough_due).verify!(walkthrough, head)
      evidence = { 'review_evidence' => @review_evidence.call(head, base:) }
      verify_gate unless gate['source'] == 'github'
      evidence
    end

    def reconcile_queued_replay(initial, current, head)
      unless current['state'] == 'MERGED'
        verify_snapshot(current, head)
        @target.unchanged!(initial, current, @github)
      end

      @submission.reconcile_queued(initial, current, head)
    end

    def verify_snapshot(pull, head, target = nil)
      verify_identity(pull, head)
      target&.validated!(pull, @github)
      verify_submission_mode(pull)
      verify_native_state(pull)
    end

    def verify_identity(pull, head)
      raise Error, 'PR head changed; refresh verification and walkthrough' unless pull['headRefOid'] == head
      raise Error, 'PR must be open and not a draft; mark a draft ready for review with `gh pr ready` first' unless
        pull['state'] == 'OPEN' && pull['isDraft'] == false

      raise Error, 'GitHub PR identity is missing' unless nonempty_string?(pull['id'])
      raise Error, 'GitHub PR base is missing' unless nonempty_string?(pull['baseRefName'])
    end

    def nonempty_string?(value) = value.is_a?(String) && !value.empty?

    def verify_submission_mode(pull)
      queue_enabled = pull['isMergeQueueEnabled']
      in_queue = pull['isInMergeQueue']
      verify_queue_state(pull, queue_enabled, in_queue)
      return if in_queue
      return if pull.key?('autoMergeRequest') && pull['autoMergeRequest'].nil?

      raise Error, 'Existing or unknown delayed auto-merge blocks immediate merge'
    end

    def verify_queue_state(pull, queue_enabled, in_queue)
      booleans = [true, false]
      raise Error, 'Merge queue state is unknown' unless booleans.include?(queue_enabled) && booleans.include?(in_queue)
      raise Error, 'Merge queue state is inconsistent' if in_queue && !queue_enabled

      raise Error, 'Merge queue state is inconsistent' unless in_queue || pull.fetch('mergeQueueEntry', false).nil?
    end

    def verify_native_state(pull)
      unless pull['isInMergeQueue']
        verify_merge_state(pull, CiReviewWait.allowed_merge_states(merge_state_wait, pull['isMergeQueueEnabled']))
      end

      verify_review_state(pull)
    end

    def verify_merge_state(pull, allowed)
      return if allowed.include?(pull['mergeStateStatus'])

      raise Error, "GitHub merge state is not #{allowed.join(' or ')}: #{pull['mergeStateStatus'].inspect}"
    end

    def verify_review_state(pull)
      return if pull.key?('reviewDecision') && [nil, 'APPROVED'].include?(pull['reviewDecision'])

      raise Error, 'Required reviews are not satisfied or their state is unknown'
    end
  end
end
