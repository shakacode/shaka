# Catch up on a stale T3 thread

Report where the work stands in chat and change nothing. Tstack's `catch-up`
treats this request as permission to close PRs, comment, force-push, clean up
and settle the thread. Under Shaka, each of those needs its own request.

From Intake through the final `handoff`, apply the workflow's **review-only**
exception. Ask questions and list owed items in chat. Skip `claim`, and leave
the thread title, branch, accepted head, labels and WIP Details as they are.

## Read live state

Take the goal and past decisions from the thread. Its last status and next
step are history, as is WIP Details, so check each against a live read:

1. **PR:** find it in the request, `t3_thread_read` or `list_thread_pull_requests`,
   whose state is only the last known. Run `handoff` without `--head`, then `pr`
   and `comments --head SHA`, adding `--merged` if it merged. Say so if WIP
   Details names another owner.
   - **Merged or closed:** trust `state` over a leftover `awaiting-*` label.
     Git still shows the branch as unmerged after a squash merge. Skip
     `branch check`, whose advice for a deleted branch is to push it again.
   - **Open:** run `branch check` and report any state that would pause work.
2. **Local work:** in the task's worktree, check `git status` and stashes.
   Fetch `pull/NUMBER/head`, then list commits the PR lacks with
   `git log PR_HEAD..BRANCH`. `branch check` reports `unchanged` even when
   such commits exist. Without a PR, compare with the base.
3. **Need:** unless the work merged, fetch the base. Check whether the problem
   remains there and whether another PR covers it.

Report anything you could not read as unknown.

## Report, then stop

Give four short items, linking the PR and naming its live head:

- **What this is:** the problem and whether it still matters.
- **Where it stands:** live state, and what changed since the thread's last status.
- **What's left:** owed items, unpushed work and who acts on each.
- **Next step:** one recommended action or decision.

If the work is finished or obsolete, name each PR, issue, process, worktree
or thread you would close, clean up or settle. Act only on the ones the user
then approves. A reply to continue resumes delivery
[as the original owner](delivery.md#recover-an-unfinished-pr). It approves no
merge, closure or cleanup.
