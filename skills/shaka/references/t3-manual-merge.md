# Leave the ready PR for the user

Skip Tstack’s `full-stop` commands and permissions. Use the user’s latest
clear task decision over defaults and stale WIP. If the user clearly chose
Auto for this task, return to Shaka’s normal workflow without asking again.
That includes “Keep Auto. Fix the header, full stop.” used for emphasis.

When the user reserves the merge, record PR-only scope and explicit Ask
in the existing task record. This supersedes earlier merge permissions
and delegations. Keep `wip.merge_authority` at `ask` and add “user will
merge” to progress in `wip.state`. Complete required reviews and Finish’s
Ask handoff. Leave merging or queueing to the user until they explicitly
change scope. Neither a reviewer’s approval nor `merge-approved` changes it.

Only when merge intent is unresolved, including when just the WIP reminder
survives, keep Ask provisionally. Confirm with the user before using
Auto or acting on any merge approval. WIP grants no authority. If history
is missing and nothing suggests a manual merge, continue the usual
workflow with this restriction and skip the extra checks below.

For an existing PR, inspect `autoMergeRequest` and `isInMergeQueue` in
the normal `shaka pr` refresh, including on resume and CI wakes. Refresh
immediately before each push, readiness action (including checkpoint
publication) and ready handoff, even on the same commit.

If either is active or unknown, warn the maintainer the PR could still
merge. Leave merge settings alone. Defer pushes and anything that could
advance the merge or present the PR as ready. Report outstanding `handoff`
items and their owners in chat. The confirmed owner still records progress
and decisions and [withdraws stale readiness](continued-feedback.md#4-answer-each-new-request-once).
Keep the [takeover pause](t3-takeover.md#identify-the-work) before accepting
another owner’s PR.

Ask the maintainer to check GitHub and restore access to any unreadable
field you name. Lift the pause only when a fresh `shaka pr` read shows
the PR open, `autoMergeRequest` null and `isInMergeQueue` false.
