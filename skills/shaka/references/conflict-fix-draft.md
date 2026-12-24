# Publish a conflict fix while its reviews are pending

Use this path when all of these hold. Otherwise keep the normal order: review, then push.

- The task's PR is open and already a draft. This path neither opens a PR nor turns a ready one into a draft.
- `pr OWNER/REPO NUMBER` reports `mergeStateStatus: DIRTY`, so the published head conflicts with its base.
- The committed head resolves that conflict, and `evidence bind` ties passing validation to that exact head.
- Required reviews of that head are pending, and no recorded finding is an unresolved defect. A review that a
  round cap or task budget stopped still counts as pending; the push neither spends nor adds a reviewer start.

1. Read the diff for credentials and run `evidence guard`. Run Verify's `evidence verify` with `--validation` and
   without `--review`. Continue only when its validation entry is `bound` and `missing` lists only `review`; it
   still reports `not_ready`.
2. Push with `branch push --root DIR`, adding `--rewrite` after a rebase. Leave the PR a draft.
3. Publish `description` without `--validation-result` or `--review-result`, which need a finished review. Its
   own validation line then reports no result.
   Lead `summary` with the conflict fixed and the reviews still pending. In `verification.summary`, name the
   published commit and its validation result. In `verification.merge_limitations`, list each pending review
   and required check. Keep WIP Details current. If intake decided this task requires QA, run
   `record-qa OWNER/REPO NUMBER --head SHA` before the description.
4. Run `pr` again until `mergeStateStatus` is neither `UNKNOWN` nor missing for the pushed head. Report the
   conflict cleared only when it is not `DIRTY`. Read the hosted checks the push started as usual.
5. Continue the review loop. Push later repairs in the normal order, unless a new base conflict meets every
   condition above.

The push is neither review evidence nor merge approval. Once the current head has its independent
review, follow Finish: its ready checkpoint takes the PR out of draft, which can start required checks that
skip drafts. Passing required checks still gate the merge.
