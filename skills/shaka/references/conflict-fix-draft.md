# Push a conflict fix before its review

1. Confirm with `pr` that the same open draft still reports `DIRTY` and targets the expected base.
   Match its repository, branch and published SHA to the push destination and accepted head.
   Compare the changes before and after resolving conflicts, accounting for any rebase.
   If anything else changed or you are unsure, wait for normal review.
2. Run Verify’s `evidence verify` with validation alone. Exit 1 with `not_ready` is expected
   when only review is missing. Require at least one validation result and every result
   `bound` to the proposed SHA with `original.exit_code` zero. Stop on any other gap.
3. Scan the diff for credentials and run the usual `evidence guard`. Run
   `branch push --root DIR --expect-head SHA` with that validated SHA, adding `--rewrite`
   after a rebase. Pause on nonzero exit or unless `pushed` is true and `pushed_head` matches.
4. Confirm the same draft now shows that SHA with `pr`. If unconfirmed, report the push and pause.
   Report unknown mergeability as pending. Follow Explain’s WIP and QA rules, omitting both result
   flags from `description`. Give the SHA and validation outcome in `verification.summary` and
   outstanding reviews and checks in `verification.merge_limitations`. Leave the PR in draft.
   Resume normal review and Explain within the authorized limits.
