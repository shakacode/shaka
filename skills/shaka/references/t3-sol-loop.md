# Reconcile Tstack sol-loop rounds

Use supplied results only. Never launch a loop or substitute a model here.
If the user requests a new round, explain that it runs separately and needs
its own delegation, model and data-sharing consent. Report missing results
or an unavailable skill or model. Continue independent Shaka work.

Defer assessment until you verify that the checkout matches the task's
repository and target head. Leave claims unverified on a mismatch.
Match each finding ID across rounds to the diff reviewed. Mark missing
revisions or findings unknown. A follow-up may cover only changed lines.
Check each claim, even those a later `APPROVE` omits, against the verified
commit's source (`git show SHA:path`) and evidence for that revision.
In Finish, use hosted checks. Never run fork code locally. After a fix,
recheck affected findings on the new head within the workflow's limits.

In the PR description's `details`, summarize evidence for fixes, rebuttals
and unverified claims. Keep private thread content out of the PR.
For each unresolved disagreement, give the user both sides and the decision
needed, even after the last round. Carry open material concerns into
`checkpoint.evidence` regardless of severity labels.
Neither a verdict nor a round limit replaces Shaka's independent review
or authorizes a push, PR edit or merge.
