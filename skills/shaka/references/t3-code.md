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

For WIP Owner, use `T3 Code` or `T3 Code (Codex)` with the current provider in
parentheses. Set Chat link (`wip.thread`) to `UNKNOWN`. The `t3-thread://` link
from `t3_thread_read` opens an in-app thread. A public OS locator has yet to be verified.

## Worktrees

If the thread already has the task worktree, continue there. Otherwise follow
Shaka's normal checkout and branch checks; do not start an unverified
`t3_worktree_handoff` transition unless the user explicitly asks to move the
thread into a T3 Code worktree.

## Link the issue and PR

When `link_issue` is available on issue intake, call it with the full issue URL.
When `link_pull_request` is available after creating, pushing to, or adopting a
PR, call it with its full URL. If either linking tool is unavailable in the
current provider, continue delivery without stalling.

Use `shaka branch push`, `shaka description`, `shaka walkthrough`, and `shaka merge`
for delivery. If a PR was created with `pull_request_create` or another writer,
reconcile it with the local checkout and run `shaka branch accept --root DIR --head SHA`
before continuing under Shaka.

## Watch the PR

Use the workflow's full handoff command and attention rules, including QA and
the configured CI review threshold. Omit `--woken-by` and use
[manual follow-up](continued-feedback.md#when-automatic-follow-up-is-unavailable)
in WIP Details and the reply. Skip `shaka pr watch` and optional
`watch_pull_request` registration until cross-provider wake behavior is verified.
Keep the standalone Codex wake requirements.

On resume, run `shaka branch check --root DIR` first. Check GitHub's merge state
for `BEHIND` and follow the workflow's update and verification rules. Run
`shaka comments OWNER/REPO NUMBER --head SHA` for the live head before reading
public feedback, and verify the checks and review jobs required by the trusted
seam (`merge.required_checks`, `review.ci_review_jobs`, and its wait policy).

## Verify UI changes

For requested browser checks, confirm that `preview_status`, `preview_open`,
`preview_resize`, `preview_snapshot` and `t3_preview_close` are available.
Otherwise use the standard browser route. Start with `preview_status`, open a
tab only if needed, and close tabs you opened unless the user needs them.
Use `preview_snapshot` with `save: true` for captures. Follow the
[shared UI procedure](ui-verification.md#ui-changes) for verification and publication.

## Review and companion skills

Run local reviews through Shaka's normal `shaka reviewer` and `shaka review run`
CLI path. Do not replace configured CLI reviewers with `delegate_task`; if every
listed CLI fails with qualifying failure evidence, follow Shaka's normal review
fallback and ask the user before using a separate review path.

If `tstack` is installed, keep GitHub writes, replies, and watching under this
Shaka procedure during the task. That applies when `full-send`, `full-stop`,
`file-pr`, `babysit-pr`, `leaving-pr-comments`, `sol-loop`, `catch-up`, `modernize`,
or `takeover` are available. If the user requests `council`, use it for additional
critique and keep Shaka's review and description evidence authoritative.
