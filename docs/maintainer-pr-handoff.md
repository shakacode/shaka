# Review and merge a contributor’s PR with Shaka

Ask Shaka to review a pull request (PR) before you decide whether to accept it.
A review alone leaves the PR untouched.

```text
/shaka Review only. Does this bug still occur on the default branch?
Check for competing fixes and tell me what you’d test before merging
https://github.com/OWNER/REPO/pull/N
```

Use the contributor’s PR URL. In Codex, start with `$shaka`.
You can use [any supported coding agent](coding-agents.md).
[T3 Code and Tstack](#using-t3-code-and-tstack) are optional.

## Who will finish the PR?

If the contributor is still working, share the review findings with them.
If they want help preparing a PR they opened without Shaka, ask for a
[polish](working-with-shaka.md#polish-a-teammates-pr).

```text
/shaka polish https://github.com/OWNER/REPO/pull/N with review
```

Shaka reads the hosted checks and posts a recommendation. The words
“with review” request an independent review. Shaka can commit fixes on
a writable branch in your repository. On a fork, it describes the fixes for
the author. A polish always leaves merging to a person.

If the PR already has **WIP Details**, [resume the existing Shaka task](working-with-shaka.md#resume-unfinished-work)
or take it over after the author hands it off.

## Take over the existing PR

Confirm the contributor has stopped editing and shared any unpushed work. Before
running code locally, [inspect the PR’s check scripts](workflow.md#trust-model),
including changes to `.agents/shaka/bin/` and the code they call. If you
don’t trust the branch, stick to review only.

For a fork, check that you can push to the contributor’s branch. GitHub allows it
when they turn on **Allow edits by maintainers**. Otherwise, ask them to apply
the fixes or grant access.

```text
/shaka takeover https://github.com/OWNER/REPO/pull/N
The contributor has handed off. Leave the ready PR for me to merge
```

Shaka checks the branch and latest commit against the handoff. It keeps the
original PR and discussion, runs local checks and follows your repository’s
review rules. If you need a replacement PR, agree on that separately.

To let Shaka merge, replace the last sentence with “Merge when ready”.
[Required checks and approvals](working-with-shaka.md#choose-a-merge-policy)
still apply. If GitHub auto-merge is already on or the PR is queued,
[check whether it could merge without you](working-with-shaka.md#keep-the-merge-for-yourself-in-t3-code).

## Check the fix and the author’s credit

Read what Shaka verified. If a CSV export lost dates, for example, compare
the same export before and after the fix. Check the remaining questions,
review threads and [required checks](settings.md#require-a-shaka-checkpoint-before-merge).
[Decide from the PR](pr-verification.md#decide-from-the-pr) gives a reading order
and says when to open the chat or the code.

Match the commit in Shaka’s handoff to GitHub’s latest commit. If they
differ, ask Shaka to recheck the PR before merging.

- **Manual squash.** Copy the title and body from the squash message Shaka
  links in the handoff. Look in the ready checkpoint or, if you opted out,
  a separate comment. Check the author and the `Co-authored-by` lines before
  confirming the merge.
- **Merge queue.** Before you enqueue, check [which messages GitHub keeps](reference/pr-record.md#merge-messages).
  For a squash, check the message GitHub will generate. For a rebase or
  merge commit, check the authors and trailers on the branch commits.
  If anyone would lose credit, fix it before you enqueue.

In [Shaka PR #1653](https://github.com/shakacode/shaka/pull/1653), Mark Thompson
renamed the prompt to `/shaka polish`. A maintainer restored two broken links
on Mark’s branch. Compare the [proposed squash message](https://github.com/shakacode/shaka/pull/1653#issuecomment-7988442028)
with the [merged commit](https://github.com/shakacode/shaka/commit/1dd7dba049aedef16a3e09942bda212007cc610d).
GitHub lists Mark as the author.

## Using T3 Code and Tstack

In [T3 Code](coding-agents.md#t3-code), keep the review and handoff in one
thread. If another thread contains corrections, give Shaka its link in chat.
Keep private notes out of the PR. Return to the owning thread for late reviews.

If you use [Tstack](https://github.com/t3dotgg/tstack), you can add one line
to the takeover prompt.

```text
Use Tstack’s takeover guidance to recover the original goal and identify contributors
```

[Theo shows how he takes over a contribution](https://www.youtube.com/watch?v=5Bmp9cz1JN8&t=1377s).
His workflow can replace a PR. In T3 Code, Shaka uses Tstack’s advice and
continues on the original PR.

- For an old Shaka PR, ask for a [read-only assessment with modernize](working-with-shaka.md#reassess-a-stale-pr-in-t3-code)
  in the thread that owns it.
- For [sol-loop](working-with-shaka.md#follow-up-on-tstack-sol-loop-findings-in-t3-code)
  or [council](t3-review-council.md), give Shaka the findings from each round
  and the commit reviewed. Shaka rechecks them and still runs its own required review.
- Avoid “full stop” and “full send” in Shaka prompts. Those phrases can start
  separate Tstack workflows. Tell Shaka who should merge in plain language.
