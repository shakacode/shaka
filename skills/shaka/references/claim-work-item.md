# Claim the work item

The claim shows people and other agents that a task is taken before its branch or PR
exists. It lowers the chance of double work; no tracker gives Shaka a lock.

## Check for another owner

Read the item's assignee, status, comments, and linked PRs. Read GitHub issue comments
with `comments OWNER/REPO ISSUE --issue`. Treat each of these as a collision:

- A start comment with another owner tag. The same person can run two chats, so compare
  tags as well as people. Ignore a comment whose work was merged, closed, stopped, or handed over.
- In another tracker, an assignee other than the user, or a started status with no assignee.

Report who holds the item, since when, and the latest activity, then stop for the user's
decision. An old claim may be abandoned, but only a person can release it. An item assigned
to the user, even one already in progress, is free unless another chat's start comment holds it. Continue past a collision the user already settled.

## Claim an item in another tracker

A user's request to work on an item authorizes these writes to that item: its assignee, its
status, and the comments below. Leave every other field alone. Skip a write that the user or
trusted `AGENTS.md` declines. If the connection cannot write, report the missing claim and
continue; use no other credentials.

1. Repeat the check above.
2. Assign the item to the user when it has no assignee.
3. Move an item that has not started to the team's in-progress status. When several
   statuses could fit, leave the status and tell the user.
4. Post one start comment. Begin with the workflow's AI identity line, then give the
   outcome this task will deliver, the Owner value [WIP Details](delivery.md#recover-an-unfinished-pr)
   uses, and the branch. Say that the branch is not pushed yet. Leave out local paths and
   anything the item's readers should not see.
5. Read the comments again. The earliest active start comment holds the item. If another
   task's came first, edit yours to say this task stopped, leave the assignee and status to
   that owner, and report the collision before any edit.

## Post daily progress

Post a progress comment when the item has none from this task today, in the user's time
zone, and work happened since the last one. Give what was finished, what comes next, any
blocker, and the PR link once one exists. Keep it to a few lines.

Post only from a turn that did work. A scheduled comment would report a stalled task as active.

When the task pauses, is handed over, or is abandoned before a PR exists, say so in a comment,
even on a day that already has one. Stop once the PR merges or closes; the tracker's own rules move the status then.
