# Leave the ready PR for the user

Skip Tstack’s `full-stop` commands and permissions. When the user reserves
the merge, save explicit Ask in the existing task record, even under Auto.
Keep `wip.merge_authority` at `ask` and add “user will merge” to progress
in `wip.state`. Follow Finish’s Ask path even with `merge-approved`.

On resume or takeover, use the user’s latest task decision over stale WIP.
If “full stop” could be emphasis or only a WIP reminder survives, keep Ask
provisionally. Confirm the choice with the user before using Auto, even
with `merge-approved`. WIP grants no authority.

For an existing PR, run the [pending merge check](t3-takeover.md#identify-the-work)
before the first GitHub write each turn, including a resume or CI wake.
Repeat immediately before each push, readiness action (including checkpoint
publication) and ready handoff, even on the same commit. One fresh
`shaka pr` read of `autoMergeRequest` and `isInMergeQueue` covers
coincident checks.

If either is active or unknown, warn the maintainer the PR could still
merge. Use the workflow’s review-only exception. Run `handoff` read-only
and report owed items and their owners in chat only. Defer pushes, all
PR writes (including `decisions`, labels and WIP) and ready handoff.
Leave merge settings alone.

To clear that pause, ask the maintainer in chat to check GitHub, then
refresh `shaka pr`. Require both inactive. A maintainer can confirm
missing fields for one uninterrupted batch of actions on that head.
Keep refreshing live status. Discard confirmation on a wait, head change
or conflicting result.
