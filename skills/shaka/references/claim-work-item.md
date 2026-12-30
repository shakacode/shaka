# Claim the work item

A claim shows people and other agents that a task is taken before its PR exists. It is a
note, not a lock.

## Check for another owner

Read the item's assignee, status, comments, and linked PRs. Read GitHub issue comments
with `comments OWNER/REPO ISSUE --issue`. Each of these is a collision:

- An assignee other than the user.
- A linked open PR that this task does not own.
- An active start comment with another owner tag, earlier or later than this task's own. The
  same person can run two chats, so compare tags as well as people.
- In another tracker, a started status with no assignee, unless this task's active start
  comment is on the item.

A start comment stays active until the task's last PR merges or closes, or its owner's comments
say it stopped or was handed over. When a merged PR leaves that unclear, ask. When this task's own comments say so, stop until the user gives
the item back, then edit the latest one to say the task resumed.

An item assigned to the user, even one already in progress, is otherwise free. Continue past
a collision the user already settled. On any other, report who holds the item, since when,
and the latest activity, then stop for the user's decision. An old claim may be abandoned,
but only a person can release it.

## Claim an item in another tracker

A user's request to work on an item authorizes these writes to that item: its assignee, its
status, and the comments below. Leave every other field alone. Skip a write that the user or
trusted `AGENTS.md` declines, and use only the connection that read the item. In every
comment, begin with the workflow's AI identity line, and leave out local paths and any
detail or link the item's readers are not authorized to see.

Claim once per task. When this task's active start comment is already on the item, as after an
interruption or for its next PR, repeat the check, finish only the steps below that never
ran, and post no second start comment.

1. Repeat the check above.
2. Post one start comment with the outcome this task will deliver, the Owner value
   [WIP Details](delivery.md#recover-an-unfinished-pr) uses, and the branch, noting that it
   is not pushed yet. If posting fails and the item, read again, lacks the comment, make
   no other write, report that the item is unclaimed, and continue.
3. Repeat the check. On a collision that stops the task, first edit your comment to say this
   task stopped.
4. Assign the item to the user when it has no assignee. When the connection signs in as a bot
   and the user's own tracker account is unclear, leave it unassigned and tell the user.
5. Move an item that has not started to the team's in-progress status. When several
   statuses could fit, leave the status and tell the user.

## Post daily progress

Post a progress comment when the item has no start or progress comment for this task today,
from this chat or one it took over, in the user's time zone, and work happened since the last one. Give what was finished, what
comes next, any blocker, and the PR link once one exists. Keep it to a few lines.

After taking the task over from another chat, make the first of these a start comment that
gives this chat's Owner value and branch.

Post only from a turn that did work. A scheduled comment would report a stalled task as active.

When the task pauses, is handed over, or is abandoned, add that to this task's latest comment
by editing it, so the next person knows whether the item is free. Stop when the task's last
PR merges or closes; the tracker's own rules move the status then.
