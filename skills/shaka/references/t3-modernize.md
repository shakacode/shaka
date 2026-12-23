# Reassess a stale PR with Tstack

Use [companion skills](companion-skills.md) for the assessment. Keep branch updates
in Shaka’s full workflow. A standalone [Finish](finish-pr.md) never rewrites commits.

Before rebasing, check [ownership](delivery.md#recover-an-unfinished-pr) and run
`branch check --root DIR`. If ownership or the remote head changed, preserve local
work and stop for reconciliation. Use a clean, exclusive checkout.

Fetch the PR head and its actual base. Record both SHAs and their merge base.
Compare the goal, trusted feedback from `comments`, and full diff with changes
since divergence and related open or merged PRs. Report the evidence and verdict
even if Git predicts no conflicts. For assessment alone, stop after the verdict.

- **CLOSE** if the problem is obsolete or already solved. Leave the PR open and stop.
- **REWORK** if the goal survives but the design conflicts with current APIs or
  ownership boundaries. Propose the smallest change. Replan only if rework was requested.
- **MODERNIZE** if both still fit. Only this verdict continues to the rebase.

With permission to rebase and update the branch, confirm the accepted and local
heads match the recorded PR head and the base matches the task. Rebase onto the
recorded base tip. Reassess if conflicts reveal a design change. Inspect
`git range-diff OLD_MERGE_BASE..OLD_HEAD BASE_TIP..NEW_HEAD` and the final diff
for dropped work or restored behavior. Resolve discrepancies before proceeding.

Carry the SHAs, conflict decisions and comparison into Shaka’s Verify and Explain
for the new head. Refresh trusted settings, validation and review before pushing.
Recheck ownership, the PR base and the original accepted head before publication.
Stop on any mismatch. Use only Shaka’s
`branch push --root DIR --rewrite` for the rewrite. If the branch moved, stop
and reassess. Report the push result, checks and gaps. The assessment grants
no permission to retarget, comment, close or merge.
