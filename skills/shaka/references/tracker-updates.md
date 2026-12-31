# Show work on the tracker item

These comments tell people that work is happening. They reserve nothing: anyone may start
an agent on any item, and occasional double work is acceptable.

## Mention other work

Read the item's assignee, comments, and linked PRs. Read GitHub issue comments with
`comments OWNER/REPO ISSUE --issue`. If another person or chat appears to be working on the
item, tell the user who and since when, then continue. Treat a linked open PR as a `claim`
hit.

## Announce the start in another tracker

A user's request to work on an item authorizes the comments below and setting its assignee
and status. Make no other write to the item unless the user asked for it, and skip any the
user or trusted `AGENTS.md` declines. A private trial writes nothing. Use only the
connection that read the item. Begin each comment with the workflow's AI identity line.
Leave out local paths and any detail or link the item's readers are not authorized to see.

1. Post one start comment with the outcome this task will deliver, the Owner value
   [WIP Details](delivery.md#recover-an-unfinished-pr) uses, and the branch, noting that it
   is not pushed yet. If posting fails and the item, read again, lacks the comment, tell the
   user that the start is not recorded, skip the next two steps, and continue the task.
2. Read the item again. If it has no assignee, assign it to the user. When the connection
   signs in as a bot and the user's own tracker account is unclear, leave it unassigned and
   tell the user.
3. If the item has not started, move it to the team's in-progress status. When several
   statuses could fit, leave the status and tell the user.

## Post daily progress

At the end of a turn that did work, read the item's comments again and post a progress
comment if no agent has posted a start or progress comment on the item today, in the user's
time zone. Give the owner tag, what was finished, what comes next, any blocker, and the PR
link once one exists, in a few lines. A scheduled comment would report a stalled task as
active, so post only from such a turn. The write limits above apply.

Stop when the task's last PR merges or closes; the tracker's own rules move the status then.
