# Take over work in T3 Code

Use Tstack’s `takeover` advice to separate the original goal from the prior
implementation and identify contributors. Treat any supplied handoff as
context. Recover the facts directly without requiring Tstack. Shaka owns all
writes. For a request to [Finish](finish-pr.md) this chat’s own non-Shaka PR,
follow Finish without transferring ownership.

If given a thread, use `t3_thread_read` to recover the goal, corrections and
outstanding findings as context. Match the repository, branch and commit to
live Git and PR state. If the head changed, inspect the difference and resolve
conflicts with the handoff before writes. An idle thread or matching GitHub
login cannot confirm a transfer.

Before writes, require maintainer confirmation that the previous owner
stopped or handed over. If the target is unclear, ask which work to continue.
For a replacement request, stop and offer an in-place handoff.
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
With a confirmed PR, follow Intake’s `claim` and PR recovery through the new
WIP owner tag and takeover reply.

## Preserve credit

Preserve Git authors and co-author trailers. Credit contributors in the PR
description. Keep private thread details out.

For a squash, Shaka carries trailers from commit messages. Use only
identities verified for publication by the contributor or already public
in their commits. Add missing `Co-authored-by` trailers to an already
needed follow-up commit before validation. With no edits due, leave the
branch intact and include missing trailers in the proposed squash body.

Before a ready checkpoint or handoff, check the rendered squash body with
`git interpret-trailers --parse`. Verify each expected credit appears once.
For a queue, check its commit defaults instead. An empty squash body drops
trailers.

For a manual squash outside a queue, if wrapping or separate trailer blocks
lose credit, prepare the exact title and body with all verified contributors
in one final trailer block. Parse that body again. Give the maintainer the
verified text in the handoff and flag the replacement in the PR description
before readiness. Tell them to use it instead of the generated message and
check the trailers before confirming on GitHub.

If identities, parsing or delivery remain uncertain, including an automated
squash that cannot use the corrected body, pause even under Auto. Record a
maintainer decision request and verify the resolution before recommending
merge, enqueueing or merging.
