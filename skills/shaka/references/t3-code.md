# Deliver from T3 Code

When a tool below is deferred, use the host's tool discovery (`tool_search` and `tool_call` where available).

## Name the thread

Read the current thread first with `t3_thread_read` (using the current ID from
host context) and follow the workflow's naming rules: preserve user-chosen
titles and titles of unknown provenance, and rename only when the workflow
authorizes it (such as an untitled thread or updating a title Shaka itself set
from `PREFIX #ISSUE · ...` to `PREFIX PR #NUMBER · ...` when creating or
adopting the PR). When renaming is authorized, call `t3_thread_update` with
`action: "rename"` and `title` (omitting `threadId` to target the current
thread) and read back `thread.title` with `t3_thread_read` before publication.
For `wip.task`, use the public-safe `thread.title` read back before
publication. If the ID or readback is unavailable, follow the
[WIP title fallback](delivery.md#recover-an-unfinished-pr).

For issue starts and PRs, use `T3 Code` for the host in WIP Owner.
Set Chat link (`wip.thread`) to `UNKNOWN`. The `t3-thread://` link
from `t3_thread_read` opens an in-app thread. A public OS locator has yet to be verified.

## Worktrees

If the thread already has the task worktree, continue there. Otherwise follow
Shaka's normal checkout and branch checks; do not start an unverified
`t3_worktree_handoff` transition unless the user explicitly asks to move the
thread into a T3 Code worktree.

## Link the issue and PR

When `link_issue` is available on issue intake, call it with the full issue URL.
When `link_pull_request` is available after creating, pushing to, or adopting a
PR, call it with its full URL. If a linking tool is unavailable or fails, report the missing link and
continue delivery.

If a PR was created with `pull_request_create` or another writer,
reconcile it with the local checkout and run `shaka branch accept --root DIR --head SHA`
before continuing under Shaka.

## Watch the PR

Use the workflow's full handoff command and attention rules, including QA and
the configured CI review threshold. Omit `--woken-by`. A watch request alone
grants no write authority. Apply the task scope before acting on `branch check`
or `handoff`, including on every wake.

Before triage or waiting, [check PR state and ownership](continued-feedback.md#3-handle-the-monitors-result).
On closure, merge or confirmed transfer, unregister this thread’s watch
if active and stop. Preserve local work unpushed.

- For a report-only watch, apply the workflow’s **review-only** exception
  even in the delivery thread. Report a moved head in chat. Inspect the live
  revision read-only, leaving the branch and accepted head unchanged.
  Report owed items, including missing labels or stale WIP Details, in chat
  alone. Leave the PR unchanged.
- For authorized delivery, follow the workflow’s branch reconciliation,
  acceptance and Verify steps before writes. Settle owed items.

When Tstack’s `babysit-pr` is active, [triage CI and review feedback](t3-babysit-pr.md)
before waiting and whenever T3 resumes the thread.

Keep [manual follow-up](continued-feedback.md#when-automatic-follow-up-is-unavailable)
in the reply and, for delivery, WIP Details. Cross-provider wakes remain
unverified. Skip polling and `shaka pr watch`.

Register `watch_pull_request` only when the host requires it. Finish triage
and handoff checks first. Register once and end the turn. Reuse the watch
across pushes and wakes. If registration fails, report the gap and use manual follow-up.
Call `unwatch_pull_request` on this thread’s watch before a question,
blocker or final handoff.
