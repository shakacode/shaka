# Claim the work item

A claim shows people and other agents that a task is taken before its PR exists. It is a
note, not a lock.

## Stay within the write limits

These limits cover every write below. A user's request to work on an item authorizes the
start and progress comments below and, in another tracker, setting its assignee and status.
Make no other write to the item.
Skip a write that the user or trusted `AGENTS.md` declines, and tell the user about any stale
comment that leaves. Use only the connection that read the item. In every comment, begin with
the workflow's AI identity line, and leave out any detail or link the item's readers are not
authorized to see. In another tracker, also leave out local paths.

## Check for another owner

Read the item's assignee, status, comments, and linked PRs. Read GitHub issue comments
with `comments OWNER/REPO ISSUE --issue`; tell the user about any it withheld, which are not
collisions. Each of these is a collision:

- An assignee other than the user.
- A linked open PR that this task does not own.
- An active start comment with another owner tag, earlier or later than this task's own, or
  one you cannot match to this task. The same person can run two chats, so compare tags as
  well as people.
- In another tracker, a started status with no assignee, unless this task's active start
  comment is on the item.

A start comment stays active until the task's last PR merges or closes, or its owner's
comments say it stopped. If a merged PR leaves that unclear, or this task's own comments say
it stopped, ask the user who holds the item.

An item assigned to the user, even one already in progress, is otherwise free. Continue past
a collision the user already settled. On any other, report who holds the item, since when,
and the latest activity, then stop for the user's decision. If this task's start comment is
already on the item, first change it to say this task stopped: edit it, or on GitHub rerun
`start` with Stopped because `interrupted` and State naming the other owner. If the user then
gives this task the item, change that comment back to active before editing. An old claim may
be abandoned, but only a person can release it.

## Claim an item in another tracker

Claim once per task. When this task's active start comment is already on the item, as after an
interruption or for its next PR, repeat the check, post no second start comment, and do only
the later steps the item still needs. Tell the user about a refused write.

1. Repeat the check above.
2. Post one start comment with the outcome this task will deliver, the Owner value
   [WIP Details](delivery.md#recover-an-unfinished-pr) uses, and the branch, noting that it
   is not pushed yet.
3. Repeat the check, even if posting failed. With no collision but without your start
   comment on the item, make no other write, report that the item is unclaimed, and continue.
4. Assign the item to the user when it has no assignee. When the connection signs in as a bot
   and the user's own tracker account is unclear, leave it unassigned and tell the user.
5. Move an item that has not started to the team's in-progress status. When several
   statuses could fit, leave the status and tell the user.

## Post daily progress

Post a progress comment when the item has no start or progress comment from this task today,
in the user's time zone, and work happened since the last one. Give this task's owner tag,
what was finished, what comes next, any blocker, and the PR link once one exists. Keep it to
a few lines.

Post only from a turn that did work. A scheduled comment would report a stalled task as active.

When the task pauses, or stops because it was abandoned or moved to another chat, add that to
its latest comment by editing it, so the next person knows whether the item is free. Stop
posting when the task's last PR merges or closes; the tracker's own rules move the status then.
