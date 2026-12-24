# Take over an open PR

Use this for `takeover PR_URL` or another request to take over an open PR. You become
its owner and run the full workflow on the original PR. The request alone does not
confirm that the previous owner stopped, and it changes no merge permission.

## Check before writing

Settle these, then [push access](#check-out-the-branch), before any push, comment, or
description. Ask what is missing in one question, with the evidence you found. Ask only in
chat until you own the PR; the workflow's `decisions` and labels would change it.

1. **State.** Read the live PR with `pr`. Confirm it is open, outside the merge queue
   and free of pending auto-merge. If a merge is pending or its state is unknown, warn
   that it could still land and pause for the maintainer. Leave merge settings unchanged.
   Repeat this check, and the branch-name stops below, before each push and before a ready
   checkpoint or handoff.
2. **Owner.** Require the confirmation that
   [recovery](delivery.md#recover-an-unfinished-pr) describes. Report signs of current
   work, such as recent commits or a `running` WIP note, even when the user says the
   owner stopped. Ask whether the owner has unpushed work, and settle with the maintainer
   how to recover or leave it before you publish the new owner.
3. **Head.** Compare the live head with any commit a handoff or earlier review names. If
   it moved, inspect the difference and resolve conflicts with the handoff first.
4. **Merge choice.** Resolve it as Intake does. When WIP Details records `ask` or
   `UNKNOWN` merge authority, or a resumed takeover's record is missing, keep Ask until
   the user changes that. When the user or WIP Details reserves the merge for the user, the
   task is PR-only with explicit Ask: neither `merge-approved` nor a reviewer's approval
   changes that.

A request to replace or close the contributor's PR needs its own maintainer decision.
Until then, offer to continue in place.

## Recover the goal and review history

Read the description, commits and linked issues, and read discussion only with
`comments`. Separate the goal from the author's implementation, which you may change.
List each review finding still open, and check it against the current head.

## Check out the branch

The contributor chose the branch name, so read it into variables and keep them quoted.
Never paste it into a command:

```bash
HEAD_REPOSITORY="$(gh api repos/OWNER/REPO/pulls/N --jq .head.repo.full_name)"
HEAD_BRANCH="$(gh api repos/OWNER/REPO/pulls/N --jq .head.ref)"
DEFAULT_BRANCH="$(gh api repos/OWNER/REPO/pulls/N --jq .head.repo.default_branch)"
```

Stop before the checkout when any of them is empty, or when `$HEAD_BRANCH` is `main`,
`$DEFAULT_BRANCH` or the base branch's name, or starts with `origin/`, which would shadow
the base in later checks. Leave the pushes on such a branch to the author;
offer review findings or a polish.

For a branch in the base repository, use the normal checkout.

For a fork, make a separate clone of the base repository, because worktrees share
remote settings. Fetching from the base keeps trusted settings and base comparisons off
the fork; `branch check` and `branch push` follow the push URL:

```bash
git remote set-url --push origin "https://github.com/$HEAD_REPOSITORY.git" &&
  git -c core.hooksPath=/dev/null fetch origin "pull/N/head:refs/heads/$HEAD_BRANCH" &&
  git -c core.hooksPath=/dev/null switch "$HEAD_BRANCH"
```

Treat a name the fetch refuses the same way.

Run every `claim` with `--root` at a checkout of the trusted default-branch commit, since it
can read the checkout's own settings. Pass `refs/remotes/origin/BASE` to `evidence guard
--base`; a tag or branch can shadow the short name.

`gh pr checkout` sends pushes to the fork by its own setting, which `branch check` refuses.

Bring the checkout to the live head, then prove push access before accepting it. This
writes nothing:

```bash
git push --dry-run --no-verify origin "HEAD:refs/heads/$HEAD_BRANCH"
```

Refresh the head when the push is not a fast-forward. Pause on any other failure; ask the
maintainer to have the author allow maintainer edits or apply the changes. When the GitHub
branch API does not report `protected: false` for the branch, pause until the maintainer
confirms that this Git account can push to it.

Resolve the base as Plan does, including its confirmation of an unfamiliar one, and fetch
it. Reproduce the reported problem there; if the base already solves it, report that and
stop. Run Intake's `claim` and settle any other hit.

Then fetch and read the PR once more. If anything these checks relied on changed, such as
the head, base, merge state or WIP owner, repeat them. Only then accept the head and
publish the new owner as [recovery](delivery.md#recover-an-unfinished-pr) describes. In that first note
and every later one, including the ready handoff, start `wip.state` with “Takeover”, or
“Takeover, user will merge” when the merge is reserved. A resumed task relies on it.

Before running the PR's code, read what it changes in the repository's check commands and
the scripts they call.

## Verify and fix

Check the reproduced problem on the PR head. Add fixes as separate commits after
the author's. When the branch needs the base, merge it in instead of rebasing, so the
author's commits stay as they pushed them. This also replaces Finish's rebase after an
Ask approval; ask for approval of the merged head. Continue with Verify, treating earlier
results and reviews as history until they cover the current head.

## Preserve credit

Preserve Git authors and co-author trailers. Credit contributors in the PR
description. Keep private handoff details out.

For a squash, Shaka carries trailers from commit messages, not commit authors. Use only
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
  and use `Shaka::SquashMessage.for(Shaka::GitHub.new(repo, number), content).body`
  with the verified PR and parsed squash JSON. Check with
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
