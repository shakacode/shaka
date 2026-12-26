# Push a conflict fix before its review

Verify says when this applies. `pr OWNER/REPO NUMBER --root DIR --ref SHA` shows the conflict as
`mergeStateStatus: DIRTY`. Run `evidence verify` with `--validation` and without `--review`.
Proceed only if `checks.validation` contains a `bound` result with `original.exit_code` equal to zero
and nothing is missing except possibly review. Binding confirms which tree ran, not whether it passed.
For failed validation, return to Verify.

1. Compare the validated head with the published draft and base, accounting for any rebase. If you cannot
   confirm that only the conflict resolution changed, wait for normal review.
   Read the diff for credentials and run `evidence guard`, as before any push. While the branch is still at the
   validated commit, push with `branch push --root DIR`, adding `--rewrite` after a rebase. Leave the PR a draft.
2. Check `pr` once a minute for up to five minutes. Retry while the old head is visible or the validated
   head’s merge state is missing or `UNKNOWN`. If the PR closes, another head appears, or time runs out,
   stop and report the pushed commit and last observed state. Continue on the validated draft head.
   Say the conflict cleared only if its known merge state differs from `DIRTY`.
3. Follow Explain’s QA and WIP rules. For a task requiring QA, run `record-qa OWNER/REPO NUMBER --head SHA`
   before updating the description. Publish `description` without the two result flags, so the validation line
   reads `UNKNOWN`. Give the pushed commit and its validation result in `verification.summary`, and list
   pending reviews and required checks in
   `verification.merge_limitations`.
4. Resume local review, then Explain. Once local review passes and readiness blockers are resolved, follow
   Explain’s review-ready path. Run `gh pr ready` before waiting for hosted jobs that skip drafts, even when
   the checkpoint is disabled. If the PR stays in draft through hosted review, mark it ready at the ready
   checkpoint or, with no checkpoint, once the remaining readiness conditions are met.

The push is neither review evidence nor merge approval.
