# Reassess a stale PR with Tstack

At Intake’s problem check, after verifying the checkout, trusted settings and
resume state, use [companion guidance](companion-skills.md) for a read-only
assessment. Tstack’s assumed rewrite permission does not carry over.

Check [ownership](delivery.md#recover-an-unfinished-pr) and `branch check`.
If the owner or remote head changed, preserve local work and stop for reconciliation.
Record the PR head, target branch, base tip and merge base from fresh refs.
Compare the goal, trusted feedback from `comments` and full diff with changes
since divergence and related open or merged PRs.

Report the evidence in chat and stop without changing the branch or PR.

- **CLOSE** if the problem is obsolete or already solved. Show where.
- **REWORK** if the goal survives but the design conflicts with current APIs or
  ownership boundaries. Propose the smallest change.
- **MODERNIZE** if both still fit. Give Shaka the recorded revisions for a
  separately authorized update.

For that update, follow Shaka’s full workflow. Standalone [Finish](finish-pr.md)
never rewrites commits. If ownership or the head changes, stop for reconciliation.
If the target or base tip moves, including a `behind_base` result, reassess
before any further update or push. After each authorized rebase, inspect
`git range-diff OLD_MERGE_BASE..OLD_HEAD BASE_TIP..NEW_HEAD` and the final diff
for lost work or restored behavior. Resolve discrepancies, then carry the
revisions, comparison and conflict decisions into Verify and Explain for the new head.
