# Summarize a council on the PR

For the **Council** line in **Risk and review**, set `verification.council` to one line
per PR. Give the type (advisory or formal), reviewed revision, reports returned versus
requested, outcome and any gaps. Include failed attempts. Only published Shaka council
reports count as formal review. Scores never do.

Keep the details and required evidence on one line in `verification.summary` under
**Validation and review**.

- Link the reviewed commit or put its SHA in a code span. For an unknown
  revision, put `UNKNOWN` in a code span. If the PR head differs, name both
  commits and say what you verified on the head and whether the council reviewed it.
- On refresh, check the previous summary for decisions and disagreements.
  Keep relevant open and declined findings visible even if a later round omits
  them. Mark unverified claims as previously reported. Explain changed decisions.
- Pair consequential findings with the resulting changes. Give the reason for
  declined suggestions, including remaining polish disagreements. Name open
  questions, next steps and council gaps without repeating `verification.not_verified`.
- Name each failed or missing provider. Even a completed review can lack usage.
  Label council cost as complete, partial (name omitted providers or say they're
  unknown), or `UNKNOWN` if unavailable. Never count missing usage as zero.

Fold supporting detail, earlier rounds and scores into Review history in `details`. Link to an
external score table instead of copying it.
Leave sections outside Shaka's markers intact. Keep private discussion out.

## Report Council costs

During PR polish, preserve the reported subtotal and follow the [polish usage rules](finish-pr.md).
For delivery with either type, keep a private JSON array outside the checkout. Include every requested
delegate across rounds, using the full reviewed commit and the exact `childThreadId`
and `childRunId` from T3. Omit the IDs for missing or remote runs. Never infer a
session from a directory, timestamp or conversation.

```json
[{"round":1,"commit":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","host":"codex","thread":"child","run":"run"}]
```

Use `codex`, `claude-code` or `antigravity` with that provider's local `CODEX_HOME`,
`CLAUDE_CONFIG_DIR` or `ANTIGRAVITY_APP_DATA_DIR`. List `grok` as unavailable.

With permission to publish usage, save the [ordinary snapshots](usage-reporting.md#save-usage-on-the-pr)
for handoff first. Have one task owner publish Council costs, one call at a time.
For every refresh or polish, even after rollback, use a version supporting
`--council`.

```text
shaka usage publish OWNER/REPO NUMBER --council FILE
```

Use the returned `summary` in `verification.summary` and `usage` in the description.
Keep each unresolved provider and round named in the summary, even if a retry
omits it. Keep `council_partial: true` through polish and refresh so totals show
a minimum. To clear a previous gap, set `usage.council_partial` to `false` only
after verifying the retry covers every requested delegate across all rounds
and reports complete coverage.
Add the [usual task report](usage-reporting.md) once for work absent from
the journal, including an aggregate-only implementation even when Council
records exist. Don't add an aggregate that overlaps recorded work.
Plain `usage collect` treats Council charges as a minimum
because it lacks the delegate list. Retry with the full list. A conflicting round
or commit leaves the original charge in place and the new attribution missing.

Keep IDs and paths private. Without the list or a known revision, preserve earlier
estimates as previously reported and name the gaps. If coverage is unknown,
keep `council_partial: true`. Usage never establishes formal review.
