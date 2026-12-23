# Reassess a stale PR with Tstack

Use [companion skills](companion-skills.md) for assessment only. Keep branch updates
in Shaka’s full workflow. A standalone [Finish](finish-pr.md) never rewrites commits.

Check [ownership](delivery.md#recover-an-unfinished-pr) and run
`branch check --root DIR`. If ownership or the remote head changed, preserve local
work and stop for reconciliation. Use a clean, exclusive checkout.

Fetch the PR head and its actual base. Record both SHAs and their merge base.
Compare the goal, trusted feedback from `comments`, and full diff with changes
since divergence and related open or merged PRs. Report the evidence and verdict
even if Git predicts no conflicts. For assessment alone, stop after the verdict.

- **CLOSE** if the problem is obsolete or already solved. Leave the PR open and stop.
- **REWORK** if the goal survives but the design conflicts with current APIs or
  ownership boundaries. Propose the smallest change. Replan only if rework was requested.
- **MODERNIZE** if both still fit. With permission to rebase and update the
  branch, resume Intake and Plan. Defer the rebase to Implement.

In Implement, confirm the accepted and local heads match the recorded PR head
and the base matches the task. Rebase onto the recorded base tip. Reassess
if conflicts reveal a design change. Inspect
`git range-diff OLD_MERGE_BASE..OLD_HEAD BASE_TIP..NEW_HEAD` and the final diff
for dropped work or restored behavior. Resolve discrepancies before proceeding.

Refresh trusted settings and run Verify on the new head. Carry the SHAs,
conflict decisions and comparison into Explain. Before pushing, recheck ownership
and compare the live and accepted PR heads, target branch and live base tip SHA
with the recorded values. On any mismatch, stop and reassess before publishing.
Use Shaka’s `branch push --root DIR --rewrite` for the authorized rewrite.
Report the push result, checks and gaps. The assessment grants no permission
to retarget, comment, close or merge.
