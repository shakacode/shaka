# Push a conflict fix before its review

Verify says when this applies. `pr OWNER/REPO NUMBER --root DIR --ref SHA` shows the conflict as
`mergeStateStatus: DIRTY`. The fix is validated when `evidence verify`, given `--validation` without
`--review`, reports validation `bound` and nothing missing except a review.

1. Compare the validated head with the published draft and base, accounting for any rebase. If you cannot
   confirm that only the conflict resolution changed, wait for normal review.
   Read the diff for credentials and run `evidence guard`, as before any push. While the branch is still at the
   validated commit, push with `branch push --root DIR`, adding `--rewrite` after a rebase. Leave the PR a draft.
2. Run that `pr` command until it reports the validated commit as head, with a merge state that is neither
   missing nor `UNKNOWN`. Say the conflict is fixed only when that state is not `DIRTY`.
3. Follow Explain’s QA and WIP rules. For a task requiring QA, run `record-qa OWNER/REPO NUMBER --head SHA`
   before updating the description. Publish `description` without the two result flags, so the validation line
   reads `UNKNOWN`. Give the pushed
   commit and its validation result in `verification.summary`, and each pending review and required check in
   `verification.merge_limitations`.
4. Resume local review, then Explain. Once local review passes and readiness blockers are resolved, follow
   Explain’s review-ready path. Run `gh pr ready` before waiting for hosted jobs that skip drafts, even when
   the checkpoint is disabled. If the PR stays in draft through hosted review, mark it ready at the ready
   checkpoint or, with no checkpoint, once the remaining readiness conditions are met.

The push is neither review evidence nor merge approval.
