# Reconcile Tstack sol-loop rounds

Use supplied findings without starting another round. For a requested loop
in T3, confirm permission to delegate to the chosen model and share its
inputs with the provider. Shaka review consent covers only Shaka reviewers.
If permission, the skill or the model is missing, report the gap and skip
the loop without substituting a reviewer. Otherwise use one read-only
reviewer at a time. Leave fixes and publication to Shaka.

Match each finding ID across rounds to the diff reviewed. Mark missing
revisions or findings unknown. A follow-up may cover only changed lines.
Check each claim against the current head even when a later `APPROVE`
omits it. In Finish, use source and hosted evidence. After a fix, recheck
affected findings within the active workflow's limits.

In the PR description's `details`, summarize public-safe evidence for fixes,
rebuttals and unverified claims. For each unresolved disagreement, give the
user both sides and the decision needed, even after the last round. Carry open
material concerns into `checkpoint.evidence` regardless of severity labels.
Neither a verdict nor a round limit replaces Shaka's independent review
or authorizes a push, PR edit or merge.
