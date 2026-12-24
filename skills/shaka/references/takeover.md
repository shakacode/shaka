# Take over an open PR

Use this for `takeover PR_URL` or another request to take over an open PR. Run the
workflow in its usual order on the original PR; this page adds to its steps. The request
alone does not confirm that the previous owner stopped, and it changes no merge permission.

Write nothing to the PR until [recovery](delivery.md#recover-an-unfinished-pr) publishes you
as its owner: no push, comment, description or label. Until then, ask in chat only, in one
question with the evidence you found.

## Add to Intake

- **State.** Confirm with `pr` that the PR is open, outside the merge queue and free of
  pending auto-merge. If a merge is pending or its state is unknown, warn that it could
  still land and pause for the maintainer. Leave merge settings unchanged.
- **Owner.** Get the confirmation recovery requires. Report signs of current work, such as
  recent commits or a `running` WIP note, even when the user says the owner stopped. Ask
  about unpushed work and settle with the maintainer how to recover or leave it.
- **Head.** Compare the live head with any commit a handoff or earlier review names. If it
  moved, inspect the difference and resolve conflicts with the handoff.
- **Base.** Before checking whether the problem still exists, resolve the PR's base as Plan
  does, including its confirmation of an unfamiliar one. Fetch it and run that check there.
- **Merge choice.** When WIP Details records `ask` or `UNKNOWN` merge authority, or a
  resumed takeover's record is missing, keep Ask until the user changes that. When the
  user or WIP Details reserves the merge for the user, the task is PR-only with explicit
  Ask: neither `merge-approved` nor a reviewer's approval changes that.
- **Goal.** Separate the goal from the author's implementation, which you may change. List
  each review finding still open, and check it against the current head.

Replacing or closing the contributor's PR needs its own maintainer decision. Until then,
offer to continue in place.

## Check out the branch

The contributor chose the branch name, so read it into variables and keep them quoted.
Never paste it into a command:

```bash
HEAD_REPOSITORY="$(gh api repos/OWNER/REPO/pulls/N --jq .head.repo.full_name)"
HEAD_BRANCH="$(gh api repos/OWNER/REPO/pulls/N --jq .head.ref)"
DEFAULT_BRANCH="$(gh api repos/OWNER/REPO/pulls/N --jq .head.repo.default_branch)"
```

Leave the pushes to the author, and offer review findings, when any of them is empty, when
`$HEAD_BRANCH` is `main`, `$DEFAULT_BRANCH` or the base branch's name, when it starts with
`origin/`, which would shadow the base in later checks, or when the fetch below refuses it.

For a branch in the base repository, use the normal checkout.

For a fork, make a separate clone of the base repository, because worktrees share
remote settings. Fetching from the base keeps trusted settings and base comparisons off
the fork; `branch check` and `branch push` follow the push URL. `gh pr checkout` sets a
different push destination, which `branch check` refuses. The `shaka.forkTakeover` mark
keeps the Claude Code Stop hook from reading the fork's settings.

```bash
git remote set-url --push origin "https://github.com/$HEAD_REPOSITORY.git" &&
  git config --local shaka.forkTakeover true &&
  git -c core.hooksPath=/dev/null fetch origin "pull/N/head:refs/heads/$HEAD_BRANCH" &&
  git -c core.hooksPath=/dev/null switch "$HEAD_BRANCH"
```

In that clone, run `claim` with `--root` at a checkout of the trusted default-branch commit.

In either checkout, pass `refs/remotes/origin/BASE` to `evidence guard --base`; a tag or
branch can shadow the short name.

## Add to recovery's takeover step

After Intake's checks, test push access from the live head. This writes nothing, and GitHub
can still refuse a real push; if it does, stop and ask the maintainer who should finish:

```bash
git push --dry-run --no-verify origin "HEAD:refs/heads/$HEAD_BRANCH"
```

Refresh the head when the push is not a fast-forward. Pause on any other failure; ask the
maintainer to have the author allow maintainer edits or apply the changes. When the GitHub
branch API does not report `protected: false` for the branch, pause until the maintainer
confirms that this Git account can push to it.

Fetch the base and read the PR once more. Repeat any check whose facts changed, such as the
head, base, base tip, merge state or WIP owner. Accept only the head you checked. Then,
before any edit or push, publish the WIP note with your new owner tag and post recovery's
takeover reply.

In that note and every later one, including the ready handoff, start `wip.state` with
“Takeover”, or “Takeover, user will merge” when the merge is reserved. A resumed task relies
on it.

## Add to Implement through Finish

- Before running the PR's code, read what it changes in the repository's check commands
  and the scripts they call.
- Check the reported problem on the PR head. Treat earlier results and reviews as history
  until they cover the current head.
- Add fixes as separate commits after the author's. Wherever the workflow would rebase onto
  the base, including after an Ask approval, merge the base in instead, so the author's
  commits stay as they pushed them. Under Ask, the merged head needs a new approval.
- Repeat the state check, and the branch names above, before each push and before a ready
  checkpoint or handoff.

## Preserve credit

Preserve Git authors and co-author trailers. Credit contributors in the PR
description. Keep private handoff details out.

For a squash, GitHub names the PR's author as the commit's author. Everyone else needs a
trailer, because Shaka carries trailers from commit messages, not commit authors. Use only
identities verified for publication by the contributor or already public
in their commits. Add missing `Co-authored-by` trailers to an already
needed follow-up commit before validation. With no edits due, leave the
branch intact and put the missing trailers in the proposed squash body's own last paragraph.

Before a ready checkpoint or handoff, verify every contributor’s credit
against what will survive the merge.

- For rebase and merge-commit queues, check the authors and trailers of
  the surviving branch commits.
- For a squash queue, check what its defaults include. An empty body drops
  trailers and branch messages omit credits added only to the proposed body.
- For a squash outside a queue, preview the checkpoint body read-only.
  From the trusted installation’s `lib`, require `shaka/post_implementation`
  and use `Shaka::SquashMessage.for(Shaka::GitHub.new(repo, number), content)`
  with the verified PR and parsed squash JSON. Join its `headline`, a blank line and its
  `body`, since Git finds no trailers in a body alone. Check with
  `git interpret-trailers --parse` that each expected co-author appears once and no
  other does. The standalone `squash-message` command publishes.

If credit is missing or uncertain, stop before readiness, enqueueing or
merging, even under Auto. Ask the maintainer how to resolve it. For a manual
squash outside a queue, prepare one corrected title and body with all verified
contributors in a single final trailer block. Parse it again and give the
verified text in the decision request. Keep the hold while the checkpoint
would offer a conflicting message. Recheck the resolution before continuing.
Recheck the effective message source and credit immediately before submitting
a merge or enqueue request, even at the same head.
At a ready manual squash outside a queue, tell the maintainer to use the verified message
and check the trailers before confirming on GitHub.
