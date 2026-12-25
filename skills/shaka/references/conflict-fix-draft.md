# Push a conflict fix before its review

Verify says when this applies. `pr OWNER/REPO NUMBER --root DIR --ref SHA` shows the conflict as
`mergeStateStatus: DIRTY`. The fix is validated when `evidence verify`, given `--validation` without
`--review`, reports validation `bound` and nothing missing except a review.

1. Read the diff for credentials and run `evidence guard`, as before any push. While the branch is still at the
   validated commit, push with `branch push --root DIR`, adding `--rewrite` after a rebase. Leave the PR a draft.
2. Run that `pr` command until it reports the validated commit as head, with a merge state that is neither
   missing nor `UNKNOWN`. Say the conflict is fixed only when that state is not `DIRTY`.
3. Publish `description` without the two result flags, so its own validation line reads `UNKNOWN`. Give the pushed
   commit and its validation result in `verification.summary`, and each pending review and required check in
   `verification.merge_limitations`.
4. Continue the review loop, then Finish. Its ready checkpoint takes the PR out of draft. If the checkpoint is
   opted out, run `gh pr ready` once review is settled and no merge warning remains. Leaving draft can start
   required checks that skip drafts.

The push is neither review evidence nor merge approval.
