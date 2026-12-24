# Take over work in T3 Code

Find the work here, then follow [the takeover procedure](takeover.md) for the PR.

Use Tstack’s `takeover` advice to separate the original goal from the prior
implementation and identify contributors. Treat any supplied handoff as
context. Recover the facts directly without requiring Tstack. Shaka owns all
writes. If asked to [polish](finish-pr.md) this chat’s own non-Shaka PR,
follow that procedure without transferring ownership.

If given a thread, use `t3_thread_read` to recover the goal, corrections and
outstanding findings as context. Match the repository, branch and commit to
live Git and PR state. An idle thread or matching GitHub
login cannot confirm a transfer.

If the target is unclear, ask which work to continue.
Preserve reachable local work as in [PR recovery](delivery.md#recover-an-unfinished-pr).
Record unreachable work as unknown.

## Identify the work

When given a branch or a thread without a PR link, find the PR before writes.
A slug can miss an exact branch. Read the live `refs/heads/BRANCH` SHA
from origin’s verified push repository. Page through all open PRs in the
confirmed PR destination with `pull_request_list`. For matching branch names,
use Shaka’s `pr` to compare `headRepository`, `headRefName` and `headRefOid`
with the push repository, branch and SHA. Stop on incomplete, ambiguous or
conflicting results and ask for the PR link.

Without an open PR, report what you found and return the maintainer to
the original chat and checkout. Stop before branch acceptance or publication.

Once you have the PR, follow [its checks](takeover.md#check-before-writing).
