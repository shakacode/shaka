# Leave the ready PR for the user

Skip Tstack’s `full-stop` commands and permissions. Use the user’s latest
clear task decision over defaults and stale WIP. If the user clearly chose
Auto for this task, return to Shaka’s normal workflow without asking again.
That includes “Keep Auto. Fix the header, full stop.” used for emphasis.

When the user reserves the merge, save explicit Ask in the existing task record.
Keep `wip.merge_authority` at `ask` and add “user will merge” to progress
in `wip.state`. Follow Finish’s Ask path even with `merge-approved`.

Only when merge intent is unresolved, including when just the WIP reminder
survives, keep Ask provisionally. Confirm before using Auto, even with
`merge-approved`. WIP grants no authority.

For an existing PR, run the [pending merge check](t3-takeover.md#identify-the-work)
before the first GitHub write each turn, including a resume or CI wake.
Repeat immediately before each push, readiness action (including checkpoint
publication) and ready handoff, even on the same commit. Reuse a fresh
`shaka pr` read from wake triage for the same check. Inspect
`autoMergeRequest` and `isInMergeQueue`.

If either is active or unknown, warn the maintainer the PR could still
merge. Leave merge settings alone. For actionable feedback on an open PR,
the confirmed owner still [withdraws stale readiness](continued-feedback.md#4-answer-each-new-request-once).
Defer pushes, all other PR writes (including `decisions`, labels and WIP)
and ready handoff. Run `handoff` read-only and report owed items and
their owners in chat only.

Ask the maintainer in chat to check GitHub. Name any unreadable field
and ask them to restore access if needed. Resume writes only when a fresh
`shaka pr` read shows the current PR open, `autoMergeRequest` null and
`isInMergeQueue` false.
