# Reassess a stale PR with Tstack

At Intake’s problem check, after verifying the checkout, trusted settings and
resume state, use [companion guidance](companion-skills.md) for a read-only
assessment. Tstack’s assumed rewrite permission does not carry over.
During assessment, ask questions only in chat, including when the companion
is missing. This read-only request is exempt from publishing `decisions`
and applying `awaiting-answer`.

Check [ownership](delivery.md#recover-an-unfinished-pr) and `branch check`.
If the owner or remote head changed, preserve local work and stop for reconciliation.
Record the PR head, target branch, base tip and merge base from fresh refs.
Compare the goal, trusted feedback from `comments` and full diff with changes
since divergence and related open or merged PRs.

Use the review-only handoff. Report the evidence and any owed items in chat.
Stop before claiming work, changing the branch or writing to the PR, including WIP Details.

- **CLOSE** if the problem is obsolete or already solved. Show where.
- **REWORK** if the goal survives but the design conflicts with current APIs or
  ownership boundaries. Propose the smallest change.
- **MODERNIZE** if both still fit. Give Shaka the recorded revisions for a
  separately authorized update.

For that update, use Shaka’s full workflow and ownership checks. Standalone
[Finish](finish-pr.md) never rewrites commits. Before updating and immediately
before the guarded push, compare the live PR head, target and base tip
with the recorded revisions. Pause on unreadable refs. If the PR head
differs, repeat the full assessment even if `branch check` says `unchanged`.
On any base change, including `behind_base`, repeat
the assessment before proceeding. For a verified fast-forward on the same
target, review just the full delta against the goal and design unless the
verdict is uncertain. Stop if the change no longer fits.

After each authorized rebase, inspect
`git range-diff OLD_MERGE_BASE..OLD_HEAD BASE_TIP..NEW_HEAD` and the final diff
for lost work or restored behavior. Resolve discrepancies, then carry the
revisions, comparison and conflict decisions into Verify and Explain for the new head.
