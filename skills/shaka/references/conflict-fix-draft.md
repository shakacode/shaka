# Push a conflict fix before its review

Verify says when this applies. `pr OWNER/REPO NUMBER` shows the conflict as `mergeStateStatus: DIRTY`. The fix is
validated when `evidence verify`, given `--validation` without `--review`, reports validation `bound` and nothing
missing except a review.

1. Read the diff for credentials and run `evidence guard`, as before any push. Push with `branch push --root DIR`,
   adding `--rewrite` after a rebase. Leave the PR a draft.
2. Run `pr` until it reports the pushed head with a known merge state, neither missing nor `UNKNOWN`. Say the
   conflict is fixed only when that state is not `DIRTY`.
3. Publish `description` without the two result flags, which leaves its own validation line empty. Give the pushed
   commit and its validation result in `verification.summary`, and each pending review and required check in
   `verification.merge_limitations`.
4. Continue the review loop, then Finish. Its ready checkpoint takes the PR out of draft, which can start required
   checks that skip drafts.

The push is neither review evidence nor merge approval.
