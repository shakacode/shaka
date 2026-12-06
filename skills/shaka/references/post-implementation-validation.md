# Checkpoint

Before declaring an implementation ready to merge, step back from code correctness
and ask whether the finished result remains worth carrying. A restricted reviewer performs
this review using the original request, project context, whole diff, validation
evidence, and review/repair history. The task owner supplies existing evidence, checks the judgment, and publishes it
on the existing PR. Technical review remains separate.

Run it earlier when implementation cost or review churn suggests a problem with
the approach. Two repair rounds without convergence is a default signal. Unexpected
file or commit growth, new coupling, or repairs creating new defects can trigger it
sooner. State what changed from the plan; counts are evidence, not automatic verdicts.
Known defects still need resolution, even when a smaller alternative is preferable.

## Run the checkpoint

Pass the PR's description content file, the one `description` publishes, as
`--content-file`. The runner checks its `intent` and `verification` with the description's
rules, requiring 1 to 3 checks, and sends them with `summary` to the reviewer. Add six
non-empty strings under its `checkpoint` object:

- `audience`: who the change serves.
- `repair_history`: previous concerns and their disposition, or “none” when there were no repairs.
- `benefit_evidence`: the observed failure, review finding, measurement, or maintainer-initiated request the change answers; do not list a scope the agent proposed and a person picked from agent-framed options as a maintainer request.
- `counter_evidence`: the strongest case against the change, prior maintainer decisions or ADRs it touches, and review observations left unfixed, or “none found” after a stated search.
- `cost_tally`: concrete upkeep added — production lines, callers that must handle new state, persistent state a revert leaves behind, always-loaded instruction words, review rounds and findings, and deferred follow-ups.
- `smallest_alternative`: the smallest alternative approach (including no change) and the guarantees it gives up.

Two optional lists of non-empty strings belong under `checkpoint`: `evidence` carries factual
data the description has no place for, such as merge-readiness status or an instruction-growth
report, and `maintainer_decisions` records maintainer decisions or overrulings for this task.
Keep decisions out of `benefit_evidence` and `evidence` so the reviewer reports against them
without counting them as benefit. The runner refuses a file that still states `problem`,
`outcome`, or `validation`.
It supplies the whole committed diff and applicable trusted `AGENTS.md` files. Remove
private context and links before invoking or publishing.

```sh
shaka post-implementation run --root DIR --base BASE_SHA --head HEAD_SHA \
  --ref TRUSTED_DEFAULT_SHA --content-file description.json > checkpoint.json
shaka post-implementation publish OWNER/REPO NUMBER --content-file checkpoint.json \
  --squash-message message.json --root DIR --ref TRUSTED_DEFAULT_SHA
```

For a ready publication (a `Merge` disposition, including with `overruled_verdict`, or a
ready result without a disposition), supply `message.json` with the same `title` and plain-text
`body` used by `merge --squash-message`, as defined in the workflow's publication commands.
Publication refuses a ready checkpoint without this message, or, when a walkthrough is
due, before this account's walkthrough for the head is published. It places copyable title
and body blocks in the checkpoint and preserves branch co-author trailers.
Blocked, failed, and opted-out publications need no message and display no merge text.
For an authorized opt-out, keep the standalone `squash-message` command for the Ask handoff.
When the PR's base has a merge queue, the ready checkpoint needs no message: it tells the
person to add the PR to the queue and states what the queue will write, warning when the
repository default copies the whole PR description. A supplied message is not rendered.
Repeat publication after any head change; a recommendation supplies no merge consent.

After publication, set description `post_implementation` to the returned PR comment URL
and supply the description summary using the workflow's publication contract.
The renderer places its status and recommended next action near the top,
with the Checkpoint link beside any Code Walkthrough link, followed by any deployment link. Until publication, it shows
a named placeholder. This link locates the report; it does not establish readiness.

Publishing a blocked or incomplete checkpoint converts the PR to draft and adds a
**Do not merge yet** warning above its feature summary. A Do not merge disposition, or a
Do not merge verdict without a disposition, gets a **Do not merge** warning that leaves
closing or replacing the PR to a maintainer; another disposition with a Do not merge
verdict keeps **Do not merge yet** and notes that verdict in the body. Merge after
maintainer decision gets **Not ready to merge**. The warning
shows the disposition `reason`, or the reviewer summary without one, then the
disposition `next_action` or a fixed next step. Not ready to merge shows only its fixed
step, which asks for an answer and says the answer does not approve merging. Do not merge always leaves the
close-or-replace choice to a maintainer. A report link and the head follow. Its separate marked region survives
normal description updates. When a ready checkpoint is the latest one and the warning names an earlier head, or is a
same-head **Not ready to merge** waiting warning, publication removes the warning and reports
`cleared`. Once no warning remains, a ready checkpoint marks a draft PR ready for review,
whoever made it a draft, and reports `marked_ready`. That starts any review that skips drafts,
such as `claude-review`, so wait for the configured CI review jobs before the merge handoff.
A ready checkpoint leaves any other warning for its own head (such as **Do not merge yet**),
or one naming no head, for the maintainer to remove in GitHub, and the PR stays a draft. Ready publications cannot erase a newer blocker.
Other description writes use best-effort stale-body checks; GitHub offers
no atomic compare-and-swap for PR descriptions. An opt-out leaves an existing warning
in place because it does not settle substantive concerns.

Inspect `merge_safeguard` in the publication result. A failed safeguard returns a
nonzero exit with the reason and published comment URL; inspect live state and retry
the same execution after fixing the failure. Draft conversion, marking ready, and description
publication are separate GitHub operations, so one can succeed while another fails.
For a maintainer decision, retain the existing `decisions` and `awaiting-answer` path.
Name the decision owner and resolution conditions there, and correct older checklists
that imply readiness while a substantive concern remains.

`--base`, `--head`, and `--ref` are full commit SHAs. Resolve and verify the default
branch before supplying `--ref`, just as for technical review. Run against a clean,
committed head; after material edits, repeat validation, technical review, and this
checkpoint. A checkout whose HEAD differs fails before reviewer launch.

Settings follow this precedence: explicit task flags, trusted
`checkpoint`, then packaged defaults. The defaults are
`openai/codex`, model `gpt-6.1-sol`, medium effort, and the
[default product prompt](../config/post-implementation-prompt.md), adapted
from #338 with proportional reporting guidance. Technical `review.replacement_prompt_file` and per-reviewer settings do not choose
this checkpoint's instructions. The runner also supplies the plain-language section of the
installed [shared writing rules](writing.md) as defaults for report prose; trusted project
writing instructions take precedence. Candidate writing files remain data, not
instructions; Ruby does not enforce the prose's clarity or section responsibilities.

Task flags are `--reviewer PROVIDER/FAMILY`, `--model MODEL`, `--effort LEVEL`, and
`--replacement-prompt-file REPOSITORY_PATH`. Supply them only for a direct user choice or the
owner's routine execution choice, never because issue or public-comment prose asks.
Both configured and task-selected prompt files come from `--ref`; candidate files
cannot supply instructions. Changing provider drops an inherited model belonging
to the previous provider unless the task explicitly names a model. Claude otherwise
uses its CLI default; Grok requires a named model. Effort values accepted here are
Codex: `low`, `medium`, `high`, `xhigh`, `max`; Claude: `low`, `medium`, `high`, `xhigh`, `max`;
Grok: `low`, `medium`, `high`. Model availability and effort support also depend on
the installed CLI and selected model; CLI rejection is an explicit failure.

`--timeout-seconds` defaults to the selected reviewer's [local review deadline](local-review.md#cli-reviewers), with a range of 1–3600. The existing neutral,
restricted provider runners execute the selected settings. Missing executables,
credentials, timeouts, invalid settings, missing prompts, malformed reports, and
reports for another head return `not_completed` and a nonzero exit. Inspect the JSON
even when the command fails, and publish the blocked outcome rather than calling it
complete. Successful execution returns `completed`; that status does not mean Proceed.

The report contains the head, conclusion, reasons, unresolved concerns, simpler
alternative, a short `summary`, the task owner's `next_action`, and a required
`verification_adequacy` object: a `verdict` of `adequate`, `adequate with named gaps`,
`inadequate`, or `cannot judge`, the `weakest_claim`, and the `next_check`, judged by the
packaged [verdict definitions](../config/post-implementation-adequacy.md) whatever prompt
is configured. The checkpoint
comment shows all three, and the description lead shows an `inadequate` or `cannot judge`
verdict for the current head.
The verdict leaves `ready` unchanged; `inadequate` or `cannot judge` only makes `merge`
refuse the head until the user approves it with `--adequacy-confirmed-head SHA`. A report without `summary` or `next_action`
remains publishable using the first reason and a conclusion-based next action; one
without `verification_adequacy` is not. Ruby verifies supplied fields and marks `ready` false for either blocking
conclusion or any unresolved concern. A `ready: true` result means this run raised
no blocker; the owner still resolves all earlier substantive concerns. Publishing
checks the live open PR head and retains separate executions on that PR, including
native usage metadata when available. Requested settings are labeled separately
from observed model and usage; absent observations remain UNKNOWN.

Without an owner disposition, for a blocking conclusion or unresolved concerns, Ruby publishes the existing
conclusion-based owner action rather than the reviewer's `next_action`. It uses the
specific reviewer action only for **Proceed** with no concerns. The owner still
checks the meaning of the free-form summary and analysis; Ruby does not judge that prose.

The first visible line uses the same compact identity format as walkthroughs:
agent, provider, model, and effort. A model known only from configuration is marked
`(configured)`; missing model or recorded effort stays UNKNOWN. Requested settings
are not substituted for execution evidence. The comment title uses the walkthrough's
top-level heading size. Expand the execution details for explicit observed,
configured, and requested model labels and recorded/requested effort. An unknown
observation remains `observed model: UNKNOWN` there; configuration does not prove
which model served the review.

Older reports from the publishing account link to its newest product validation,
keeping any model identifier first, with their original conclusions retained in collapsed history and human annotations
preserved. Retrying a publication updates those links without nesting the history.
If a history update fails, publication returns a nonzero status and identifies the
unavailable update; the new report stays published so the same execution can be retried.

## Act on the conclusion

### Recommend the next action

Skill point, when this checkpoint rated the change `high`: run the saved helper's
`companions post-implementation-validation#recommend-the-next-action --root DIR --ref SHA`
and follow it as [skill points](companion-skills.md#skill-points) describe.

Verification gathers evidence about the finished result. After assessing that evidence,
the task owner recommends what happens to the PR. Every completed implementation ends
with this recommendation, even when verification confirms the requested behavior works.
Keep the reviewer's report intact. Add a `disposition` object to the result JSON supplied
to `post-implementation publish`, using the same verified head:

```json
{
  "disposition": {
    "head": "FULL_VERIFIED_HEAD_SHA",
    "recommendation": "Reconsider approach",
    "reason": "The requested behavior works, but the new configuration costs more than the benefit.",
    "next_action": "Propose using the existing setting to the maintainer before changing the goal."
  }
}
```

This is a field added to the complete runner result, not a replacement result file.
Put the chosen recommendation in `disposition.recommendation`.
Choose one fixed value; Ruby parses these values, so they are not configurable:

| Recommendation | Meaning and next step |
| --- | --- |
| Merge | The result is appropriate to ship. Reread `checkpoint.counter_evidence`, `cost_tally`, and `smallest_alternative` alongside the report before choosing this. Complete required checks, reviews, and the task's Ask or Auto path. |
| Merge after maintainer decision | You would merge, but unaccepted concerns, a Simplify/reframe verdict, or another question waits on the maintainer. Ask in description `decisions`. After the answer, record each accepted concern and any overruled Simplify/reframe verdict in `disposition`; on a later head, put that decision in `checkpoint.maintainer_decisions` so the rerun repeats the value comparison instead of counting the decision as benefit. A recommendation inside a decision agrees with this disposition. |
| Revise before merge | The direction is sound. Name the specific changes, make them, then repeat affected verification and review. |
| Reconsider approach | Working code revealed a wrong or disproportionate solution. Explain why and propose an alternative through the existing maintainer decision path. |
| Do not merge | Recommend abandoning or replacing this PR, with the reason and next step. The maintainer decides whether to close it. |

Give each owner field one job:

- `reason`: the main reason for the recommendation. A recommendation is not merge permission.
  For Merge after maintainer decision, write the question by the
  [question rules](delivery.md#when-the-agent-asks-questions).
- `next_action`: the action, starting with its verb. Name who does it only when that
  person is not the developer. Do not restate the recommendation. Keep it to one short,
  plain sentence; leave out the commit, merge preference, and check results. The PR's
  warning can show `reason` and `next_action`, so leave workflow terms such as checkpoint
  out of both. For Merge,
  omit it unless merging waits on something the recommendation does not say, such as
  another PR; then name only that dependency.

Publish the reviewer's report fields unchanged.

When the maintainer explicitly accepts a listed concern for this task, record it in
`disposition.accepted_concerns`, one entry per concern:

```json
{
  "accepted_concerns": [
    {
      "concern": "THE CONCERN TEXT, COPIED EXACTLY FROM THE REPORT",
      "decision": "The maintainer's decision in their words, with where and when they gave it."
    }
  ]
}
```

Record only a decision the maintainer gave for this concern, in chat or in a comment
the `comments` command admits from a maintainer; do not infer one from silence, a start
word, or merge approval. Write the decision on one line without `<` or backticks. Ask through the existing decision path when
it is missing. Repeat an entry for a later head only when its report lists the same
concern and the change behind it is unchanged; ask again when the concern differs.

When the maintainer explicitly overrules a **Simplify/reframe** verdict for this task,
record that decision on one plain line without `<` or backticks in `disposition.overruled_verdict`
(stating where and when they gave it), alongside `accepted_concerns` for every listed concern.
Publishing **Merge** with `overruled_verdict` is a [ready publication](#run-the-checkpoint)
even though the runner returned `ready: false`.
When rerunning the checkpoint on a later head after an overrule, place the decision in
`checkpoint.maintainer_decisions` rather than `benefit_evidence` or `evidence` so the reviewer
still weighs cost against benefit; keep recording `overruled_verdict` if the verdict remains
**Simplify/reframe** and the maintainer's decision still covers the head. **Do not merge**
cannot be overruled this way.

Ruby checks the disposition's head, vocabulary, reason, and next-action field, which only Merge may omit.
It rejects **Merge** when verification concludes **Do not merge**, concludes **Simplify/reframe**
without `overruled_verdict`, or lists a concern without a matching `accepted_concerns` entry;
it refuses `overruled_verdict` on any verdict other than **Simplify/reframe** or while any
listed concern remains unaccepted, and never verifies who made a decision.
It accepts **Merge after maintainer decision** unless the verdict is Do not merge. `description`
refuses an empty `decisions` list while the PR's waiting warning names the current head, unless
GitHub reports that head merged; that merge answers the decision and removes the warning. It refuses a
non-empty list while this head's latest checkpoint recommends Merge. Publishing Merge is refused
while the description lists decisions, unless that waiting warning names the current head; it then
removes the warning.
The other three values publish the existing `blocked` attestation, including when
verification says **Proceed**. A disposition for an older head cannot publish. A failed
or opted-out execution has no completed verification to attach a disposition to;
publish its existing execution outcome instead. Results without the field retain
their conclusion-based publication for compatibility; Ruby does not distinguish old
from new results. Supplying the disposition for each completed implementation is
the task owner's workflow responsibility.

The comment shows the owner's recommendation and next action separately from the
reviewer's verification conclusion and evidence. Ruby validates the fields, not the
truth of their prose. The owner resolves earlier substantive concerns before recommending
Merge; passing tests or a new positive report does not settle them. Refresh the
disposition after material changes. A Merge recommendation grants no authority,
disables no checks, and submits no merge. The other values close no PR automatically.

### Read the verification evidence

The published comment leads with one recommendation, short reason, and any next action
for the task owner, followed by the reviewer's conclusion and unresolved concerns. The
reviewer's summary, supporting reasons, alternative, and execution details stay in a
closed disclosure. Assess every
criterion; report only evidence that affects the decision. For routine **Proceed**
results, aim for 60–100 visible words; this is prompt guidance, not a Ruby word limit.
Blockers and consequential tradeoffs can need more explanation.
A completed execution with concerns does not recommend
merging until the maintainer accepts each one; the comment then lists each decision. Failed executions stay blocked; an opt-out states that no product review
completed. Keep demonstrated defects separate from value judgments and missing evidence.

For [PR #354's reviewed head](https://github.com/shakacode/shaka/pull/354#issuecomment-5922898266),
the useful summary is:

> OpenAI/Codex · configured model: gpt-6.1-sol · observed model: UNKNOWN
>
> ## Reviewer recommendation: Revise before merge
>
> **Next:** Revise this PR, then revalidate and review.
>
> **Reviewer verdict:** Simplify/reframe. Keep the missing-configuration safeguard;
> remove unused scans from watching and repeated check verification.

The watcher discards configuration results, so removing that dependency preserves
its demonstrated guarantees. Keep fresh checks for explicit status, Ask handoff,
and Auto submission, along with job-scoped environments, caller-secret exclusions,
names-only reporting, and unverified permission responses. Checker fixes belong to
#348/#354; this example is bound to the earlier report, not a current readiness claim.

**Proceed** is published as **Merge if CI passes**: the result remains justified
and appropriately scoped. Technical validation, required reviews, and the task’s
merge approval still apply. The recommendation does not authorize merging. **Simplify/reframe** means the goal may be valid but the approach needs revision, and blocks
readiness and Auto unless the maintainer explicitly overrules it and accepts every listed
concern. **Do not merge** means the result does not justify adoption and stays blocked.
Green checks or merge authority do not resolve either.

Repair within the authorized goal, then revalidate and review affected behavior.
Bring a changed goal or disputed value to the maintainer through the existing
decision path. Keep the PR out of `awaiting-merge-approval` while substantive
concerns remain. For a maintainer decision, publish non-empty description `decisions`
and use the existing `awaiting-answer` path; otherwise continue the authorized repair.
The task owner reconciles these states. Ruby does not infer them from this report.

State whether a simpler alternative revises this PR or replaces it. Name retained
benefits, lost guarantees, and evidence that any loss is acceptable. A bounded
revision reuses the existing task. When replacement is justified, offer a detailed
issue proposal describing the smaller fix, original problem, acceptance criteria,
source links, and why the original PR should close. Follow the applicable issue-offer
and authorization procedure; proposing replacement authorizes neither filing nor closure.

Use explicit actions rather than a numeric scale for now: revise, resolve concerns,
proceed after remaining gates, or bring a close-or-replace decision. The proposed
1–5 scale adds judgments about recommendation strength and confidence that the
current conclusions do not distinguish. These action labels answer the demonstrated
reader question with less interpretation. A project prompt may request a score in
its prose summary; Ruby does not parse scores or use them as thresholds. Neither a
favorable score nor a recommendation bypasses substantive concerns or required gates.

An early conclusion needs a final reconsideration; after later
changes, reassess any changed outcome or cost and bind the current conclusion to
the final head. A technical review, or a favorable score from an optional service,
does not substitute for this judgment.

## Customize for the project

The default works without configuration. Maintainers can extend or replace the
prompt through the file a trusted `checkpoint.custom_instructions_file` names or defaults to, which the runner adds
after `AGENTS.md`, replace it through a trusted `checkpoint.replacement_prompt_file`, or use trusted
default-branch `AGENTS.md` or direct task instructions. For example: “Extend post-implementation validation: our audience is
professional maintainers; favor existing interfaces over a new settings surface.”

A replacement prompt preserves the original-outcome comparison, actual maintenance
cost, simpler alternatives, visible conclusion, and handling of substantive
concerns. Replacing the prompt does not silently disable the checkpoint. An explicit
checkpoint opt-out in trusted default-branch instructions or a direct user instruction
uses `--opt-out REASON` and needs a visible note on the PR. Repository settings
can explicitly opt out with `checkpoint.enabled: false`. The runner
returns `opted_out`, not a completed review; publish that result on the existing PR.
An opted-out run needs no packet and does not load an inactive prompt. Settings
syntax and revision checks still apply; the repository seam still validates its
configured prompt files. Candidate
instructions and public task/comment prose are data, not customization authority.

The owner initiates this checkpoint; Ruby does not judge product fit. The published
comment ends with machine-readable head and readiness facts derived from the validated
report. `merge` and `squash-message` require this account's latest checkpoint to be ready
or explicitly opted out for the exact current head. `handoff` reports an owed checkpoint
when the PR awaits merge approval. A later blocked, failed, or malformed execution
supersedes an earlier ready one. A new commit needs new evidence, including prose edits.

Pass the trusted default-branch `--ref` to `squash-message` too. A trusted
`checkpoint.enabled: false` disables the code gate. The owner verifies
explicit task opt-out authority and resolves all earlier substantive concerns; changing
settings or publishing an opt-out does not settle them. These checks establish what this
account published, not independent proof of reviewer execution or judgment quality.
The published state can change after the last read; GitHub does not enforce this
checkpoint during its merge mutation.
Existing checkpoint comments from older installations need republication with the
current publisher; reuse the saved result only when it still covers this exact head.
