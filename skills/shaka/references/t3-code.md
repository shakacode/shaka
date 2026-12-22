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

## Write PR comments with Tstack

When Tstack’s `leaving-pr-comments` is active, apply its advice only to PR
comment prose. Shaka still handles commits and PR descriptions. Keep Shaka’s
writer line as the sole attribution, removing any Tstack note from the draft.

Follow [public-comment safety](public-comments-safety.md). For top-level and
inline replies, cite evidence in the `reply` summary and distinguish judgment
from fact. Check the whole comment, including quotes and attachments, for
private details before previewing the Markdown.

Check that `reply` succeeded and returned the posted reply’s `html_url`.
If uncertain, use `comments --head SHA` to verify the URL, posting account,
target, reply key and current answer. Retry with the same key and target
only when that read confirms a missing or stale answer. An inconclusive
read leaves the post unconfirmed and the thread open. After confirmation,
apply the workflow’s `resolve` rules.

## Watch the PR

Use the workflow's full handoff command and attention rules, including QA and
the configured CI review threshold. Omit `--woken-by` and use
[manual follow-up](continued-feedback.md#when-automatic-follow-up-is-unavailable)
in WIP Details and the reply. Skip `shaka pr watch` and optional
`watch_pull_request` registration until cross-provider wake behavior is verified.
