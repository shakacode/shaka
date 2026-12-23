# Review and land a contribution in T3 Code

A contributor fixed a bug you want to ship. You have time to verify the fix and
finish the PR, but the contributor has moved on. Start with a review in the
repository’s T3 Code project.

```text
/shaka Review only. What problem does this PR solve? Does it still happen on main?
Check for overlapping work and tell me what you would verify before merging
https://github.com/OWNER/REPO/pull/N
```

Use [your provider’s Shaka invocation](coding-agents.md#t3-code) for each prompt.
For Codex, replace `/shaka` with `$shaka`. Replace the example URL with the
contributor’s PR. T3 Code keeps the thread and PR together. Shaka handles the
repository’s checks, review, publication and merge rules. [Tstack](https://github.com/t3dotgg/tstack)
is optional.

## Decide who will finish the work

| What you want | What to ask for |
| --- | --- |
| The contributor is still working, or you’re deciding whether the change belongs | Stay with review only. You get findings and gaps without changing the PR. |
| The author wants help preparing a PR from another workflow | [Polish the PR](working-with-shaka.md#polish-a-teammates-pr). Shaka uses hosted checks and leaves merging to a person. It can commit fixes on a writable same-repository branch. On a fork it describes the fix. Add “with review” for an independent review. |
| The author has handed off and you want to own the remaining work | Take over the open PR in place. Shaka runs the full delivery workflow, including local verification and the repository’s review requirements. |

If the problem is already fixed or someone else has a better solution, compare
the two changes before deciding which one to keep. Link the replacement when
explaining that decision to the contributor. A review request alone leaves both
PRs open.

## Take over the existing PR

Before local verification, [review what the branch will run](workflow.md#trust-model).
Shaka runs the PR’s own check scripts. Inspect changes to `.agents/shaka/bin/`
and the code those scripts call, especially on forks. Permission to push says
nothing about whether you trust that code. If you aren’t ready to run it, stay
with review only or use polish for hosted checks on the fork.

Confirm the contributor has stopped editing and ask about work they haven’t
pushed. An idle thread is weak evidence of a handoff. Once you know who owns
the next push, continue in the review thread.

```text
/shaka The contributor has handed off. Take over this PR in place.
Use Tstack’s takeover guidance if available. Preserve contributor credit.
Verify the reported bug and the fix. Leave the ready PR for me to merge
https://github.com/OWNER/REPO/pull/N
```

“Take over” describes the job in ordinary language. If an earlier T3 Code
thread contains corrections, give Shaka its link in the chat. Keep private
handoff notes out of the public PR.

Shaka checks the live repository, branch and commit against the handoff.
It records the new owner in **WIP Details** and keeps the discussion on the
original PR. If someone pushed since the review, reconcile their changes before
continuing. If GitHub might already merge the PR, check auto-merge and the
merge queue before resuming. [Keep the merge for yourself](working-with-shaka.md#keep-the-merge-for-yourself-in-t3-code)
explains how to handle that pause.

For a fork, check whether the contributor allows maintainer edits and whether
your account can push to the source branch. If you can’t push, ask the author
to apply the changes or grant access. If you need a replacement PR, agree on
that separately. Shaka’s T3 Code handoff stays on the existing PR.

## Use Tstack without starting a second delivery workflow

[Theo’s takeover example](https://www.youtube.com/watch?v=5Bmp9cz1JN8&t=1377s)
illustrates a useful distinction. You can keep the contributor’s goal and
credit even if you need to change their implementation.

- **Takeover and modernize.** Shaka can use the original goal and author history
  to guide the handoff. If you own a stale Shaka PR, [ask for a read-only assessment](working-with-shaka.md#reassess-a-stale-pr-in-t3-code)
  in the T3 thread that owns it before editing.
- **Sol-loop and council.** If you already have feedback, give Shaka the findings
  from each round and the commit each covered. Ask it to check which findings still apply. These
  [additional reviews](t3-review-council.md) don’t replace Shaka’s independent review.
- **Full Stop and Full Send.** These Tstack phrases can start their own workflows.
  Use the merge instruction in the handoff prompt instead. To authorize Shaka
  to merge when its requirements are met, replace the last sentence with
  “Merge when ready”. [Ask and Auto](working-with-shaka.md#choose-a-merge-policy)
  still respect required approvals and repository protections.

## Check the fix and the credit

Ask for proof someone else could repeat. For example, if an export lost dates,
compare the same input before and after the fix and check that blank dates
stay blank. Read what the agent couldn’t verify. When a check or review arrives
late, [resume the owning thread](coding-agents.md#t3-code) and check the finding
against the latest commit.

Before a manual squash merge, check three things.

1. Match GitHub’s latest commit to the checkpoint. If they differ, have Shaka
   recheck the new commit before merging.
2. Read the recommendation, open decisions, review threads and required checks.
   A passing [evidence status](settings.md#require-a-shaka-checkpoint-before-merge)
   alone doesn’t establish that the bug is fixed.
3. Copy the checkpoint’s squash title and body into GitHub. Check that the
   original author and co-authors will receive credit. Keep verified
   `Co-authored-by` lines together at the end. If a merge queue writes the
   message, check what it will retain before adding the PR to the queue.

After merge, check the resulting commit for credit and follow any **After merge**
steps in the PR description.

## Worked example

In [Shaka PR #1653](https://github.com/shakacode/shaka/pull/1653), Mark Thompson
renamed the prompt to `/shaka polish`. The maintainer continued on the same PR
and restored two links that review found would break. You can compare the
[checkpoint and proposed squash message](https://github.com/shakacode/shaka/pull/1653#issuecomment-7988442028)
with the [merged commit](https://github.com/shakacode/shaka/commit/1dd7dba049aedef16a3e09942bda212007cc610d)
to see how Mark kept credit. The follow-up was to update the evidence workflow’s
pinned Shaka revision so its failure message would suggest the new prompt.
