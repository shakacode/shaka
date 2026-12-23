# Handle a full send in T3 Code

Take “full send” as a request to make routine decisions within the user’s
task. Keep one Shaka owner for the branch, PR, watch, and merge. Skip
Tstack’s delivery commands. Its force-push and test permissions do not carry over.

Preserve review-only and PR-only limits. If another owner is active,
[verify the handoff](t3-takeover.md) before taking over. Clarify an
uncertain target or owner before writing.

Resolve Ask or Auto through Intake. The phrase alone neither selects Auto
nor approves a ready PR. If merge authority conflicts or is unclear, keep
Ask. Even with Auto, apply every Shaka and repository merge gate in Finish.
