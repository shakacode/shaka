# Deliver from T3 Code

When a tool below is deferred, use the host's tool discovery (`tool_search` and `tool_call` where available).

## Read PRs

For PR status, use `pull_request_read` with `repository`, `number` and
`include: ["checks"]` first. Use `pull_request_list` for discovery and
`ci_logs` for check logs. Skip direct `gh` calls for these reads when
the corresponding tool is available. Keep required Shaka commands.

Read discussion only through [Shaka’s trusted reader](public-comments-safety.md).
When asked to read a merged PR’s discussion, use
`shaka comments OWNER/REPO NUMBER --head HEAD_SHA --merged` with the final
PR `headSha`. Verify the squash commit separately in Git when needed.
Report any facts you cannot verify.

## Apply Tstack handoffs

When Shaka receives a “full send” request, make routine decisions within
the authorized scope. Keep Shaka as the sole delivery owner. Skip Tstack’s
`full-send` commands and permissions. The phrase leaves Intake’s merge
preference and Finish’s gates unchanged. If another owner is active,
[verify the handoff](takeover.md#add-to-intake) before writing.

On resume or takeover, check the task record and WIP Details before
defaults or GitHub writes. [Follow the manual merge procedure](t3-manual-merge.md)
for “full stop” or when chat, the task record or WIP says the user will
merge. Also use it on takeover if the record is unavailable and the
user hasn’t settled merge intent.

For Tstack `modernize`, [apply the read-only rules](t3-modernize.md) before
any Intake question or PR write. Skip direct invocation.

When the user's own prompt asks for `with council`, follow [council review](council-review.md)
from its start during Plan. It is Shaka's own review route, separate from Tstack's
`council`.

For Tstack `council` feedback on a diff or a `sol-loop` request or result,
apply the [handoff limits](t3-review-findings.md) now. Once Intake verifies
the target checkout, return there to check the findings before deciding
whether the task needs changes.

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

## Take over work

For a PR takeover, follow [the takeover procedure](takeover.md). For a thread or
branch, or with a Tstack handoff, [find the work](t3-takeover.md) first. Do both
before changing the checkout. Skip direct invocation of Tstack’s `takeover`.

## Worktrees

If the thread already has the task worktree, continue there. Otherwise follow
Shaka's normal checkout and branch checks; do not start an unverified
`t3_worktree_handoff` transition unless the user explicitly asks to move the
thread into a T3 Code worktree.

## Link the issue and PR

When Tstack's `file-pr` is active, [use it only for drafting](companion-skills.md#draft-with-tstacks-file-pr).

When `link_issue` is available on issue intake, call it with the full issue URL.
When `link_pull_request` is available after creating, pushing to, or adopting a
PR, call it with its full URL. If a linking tool is unavailable or fails, report the missing link and
continue delivery.

If a PR was created with `pull_request_create` or another writer,
reconcile it with the local checkout and run `shaka branch accept --root DIR --head SHA`
before continuing under Shaka.

## Write PR comments with Tstack

When Tstack’s `leaving-pr-comments` is active, use it only for comment prose.
Shaka owns commits, PR descriptions and [feedback](continued-feedback.md#4-answer-each-new-request-once).
Give `reply` the conclusion and evidence without Tstack’s note. Shaka signs
the reply. Distinguish facts from judgment. Remove private details, including
in quotes and attachments, before Markdown preview.

Confirm `reply` succeeded with the posted reply’s `html_url`. If missing or
uncertain, verify the URL, account, target, key and current answer through
`comments --head SHA`. Retry with the same key and target only for a confirmed
missing or stale answer. If inconclusive, report the uncertainty and leave the thread open.

## Watch the PR

On each pass, including wakes, check the live head, checks and
[trusted feedback](public-comments-safety.md). When Tstack’s `babysit-pr`
is active, apply [its scope and triage](t3-babysit-pr.md) before acting.
On closure, merge or confirmed transfer, clean up within the applicable
scope below and stop. Skip polling, companion wait scripts, heartbeats and `shaka pr watch`.

### Report only

Report in chat. Leave delivery ownership and delivery watches untouched.
For pending checks, register only in a fresh thread dedicated to this
one PR from its first request. In a delivery thread, with uncertain history,
or for a deadline or unsupported stop, give manual follow-up and stop
without any watch calls.

If checks finished, report and stop. Otherwise call `watch_pull_request`
once with the PR URL and `until: checks`. If the result doesn’t confirm
a new watch (`watching: true`, `wasWatching: false`), fall back manually.
End the turn while waiting. On wake, reuse that registration. If the head
moved, report the new status and hand back. Before a question, blocker or
final report, call `unwatch_pull_request` only for this request’s confirmed
registration.

For manual follow-up, including unavailable, interrupted or failed watches
and later feedback, give a chat resume prompt with the PR URL, request,
stop condition and “report only, no changes”.

### Delivery

In the owning thread, run the full handoff command and settle owed items
before registration. Keep attention, QA and CI review rules. Omit
`--woken-by` and use [manual follow-up](continued-feedback.md#when-automatic-follow-up-is-unavailable)
in WIP Details and the reply. Register `watch_pull_request` only when the
host requires it and this thread has no watch for the PR. Report failures
and use manual follow-up. End the turn while waiting. Reuse the watch
across pushes and wakes. Call `unwatch_pull_request` on this thread’s
watch before a question, blocker, transfer, closure, merge or handoff.
