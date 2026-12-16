# Use T3 Code's review council with Shaka

If you use the separate `council` skill (`/council`) in T3 Code alongside Shaka, the
two reviews play different roles. `/council` gives you fast, parallel feedback from
three flagship providers on design, scope, and code quality. Shaka runs your
repository's configured local adversarial reviewers on a clean committed head and
publishes the commit-bound review record and checkpoint that Shaka's merge checks use.

`/council` is a separate companion skill you install in your agent environment, not a
built-in Shaka feature. Its parallel delegates, scoring, and `## Council review` table
come from that skill and T3 Code.

## How the two reviews complement each other

| | T3 Code review council (`/council`) | Shaka local adversarial review |
| --- | --- | --- |
| **How it runs** | Starts parallel read-only delegates in T3 Code across three providers (for example, Claude, Codex, and Gemini) | Runs the repository's configured CLI reviewers against a clean committed head |
| **What it gives you** | Broad design, scope, and code critique across three providers, with round-by-round scores out of 10 | Commit-bound defect, risk, and nit findings recorded in a ledger and `# Local Adversarial Review` comment |
| **When it helps most** | Stress-testing a plan or tricky diff early, catching blind spots, or breaking a tie across providers | Checking the committed head for regressions, edge cases, contract mismatches, and merge readiness |
| **What Shaka's gates check** | Advisory input only; Shaka does not count council output as review evidence | Checked by Shaka's merge helper when an agent merges and review is required, alongside required hosted checks, approvals, and Auto limits |
| **Where results appear on the PR** | `## Council review` section outside Shaka's managed markers | `# Local Adversarial Review` comment and Shaka's managed PR description |

When an agent merges a PR, Shaka's merge helper checks posted Shaka review attestations
alongside required hosted checks, approvals, and Auto limits; clicking **Merge** on
GitHub skips the merge helper, while GitHub's own branch rules and required checks
still apply. The separate `shaka/evidence` status check does not inspect local
validation or review attestations — see
[requiring a Shaka finish before merge](settings.md#require-a-shaka-finish-before-merge)
for its exact passing conditions, including exempt authors, skip lines, and opted-out
checkpoints.

When Shaka updates a PR description, it writes only its managed description region
(`<!-- shaka:begin -->` to `<!-- shaka:end -->`, inserted at the top when a PR does
not have one yet) and, if a checkpoint blocks, a separately marked merge warning above
it. Sections outside Shaka's markers, such as `## Council review`, stay intact.

## Check provider privacy before running `/council`

Shaka's [saved review consent](coding-agents.md#give-consent-once) applies only to
Shaka's own local reviewers and covers only the providers you listed there (often
Anthropic and OpenAI). It does **not** govern `/council`, and Shaka does not check
consent before T3 Code sends content to council delegates (which may include additional
providers such as Google). Before running `/council`, verify both which providers T3
Code will call and what checkout files, uncommitted edits, or thread context those
delegates can read, and use `/council` only on material you are authorized to share
with every delegate. Keep secrets out of the checkout.

## Choose a workflow

### 1. Build and review with `/council`, then hand off to Shaka Finish

Use this when you iterate in T3 Code outside Shaka, run `/council` until real bugs are
fixed, and open a PR with your `## Council review` table (note the reviewed commit
beside the table if you expect later pushes). Then ask Shaka to finish the PR without
rewriting your commits or merging:

```text
/shaka Finish https://github.com/OWNER/REPO/pull/N with review
```

Optional additions:

- Omit `with review` to skip Shaka's local adversarial review and publish Shaka's
  description and checkpoint on top of hosted checks and your council review. On a
  writable same-repository PR, Finish can still push an ordinary fix commit if a hosted
  check fails or Finish demonstrates a defect, and then re-run on the new head.
- Add `with screenshots` when the PR changes UI that needs visual proof.

Shaka adds its managed block at the top of the PR description and leaves your
`## Council review` section intact below it. See
[Finish a teammate's PR](working-with-shaka.md#finish-a-teammates-pr) for what Finish
checks and publishes.

### 2. Run `/council` during an interactive Shaka task

Use this when Shaka owns the full task (branch, validation, PR, checkpoint, and your
merge policy) and you want three-provider feedback before Shaka runs its commit-bound
adversarial review. This mid-task handoff relies on Shaka's
[interactive mode](working-with-shaka.md#steer-a-draft-in-interactive-mode) and has
not yet been verified end to end in a T3 Code thread; use Workflow 1 above when you
want the simplest handoff between separate tools.

```text
/shaka https://github.com/OWNER/REPO/issues/N
Interactive
```

1. Shaka implements the change, runs quick checks, opens a draft PR, and pauses before
   local adversarial review and the checkpoint.
2. Run `/council` directly in your T3 Code thread once you have verified the providers
   and data each delegate can read.
3. Ask the agent to fix the real bugs `/council` found (skipping optional nits).
4. Reply `ready` when you are satisfied. Shaka then runs full validation, local
   adversarial review, the walkthrough, and the final checkpoint on the updated head.

Shaka treats the council feedback as task input and stays in charge of validation,
adversarial review, publication, and your merge policy.

### 3. Use `/council` on a plan or as a tie-breaker

To stress-test a risky design before writing code, start with Shaka's planning-only
mode and run `/council` on the resulting plan before approving implementation:

```text
/shaka Plan https://github.com/OWNER/REPO/issues/N
Planning only
```

After Shaka posts the plan, run `/council` on it in T3 Code, resolve any structural
issues, and reply to Shaka with your approved plan.

If Shaka's configured local reviewers later disagree on a finding, run `/council` to
get a third provider's perspective without changing repository settings:

```text
/council Break the tie between the Claude and Codex findings on this diff. Summarize where all three providers agree and recommend the smallest fix
```

If you commit a code or agent-instruction fix in response to that tie-breaker,
re-validate and run a fresh Shaka review on the new commit whenever your repository's
[review requirement](settings.md#reviewrequired) requires review (without a
maintainer-authorized waiver); ordinary non-instruction Markdown wording edits may
reuse the earlier review.

## Practical guidelines

- **Run `/council` before Shaka's adversarial review (except for tie-breakers).** Any
  code or agent-instruction fix committed in response to council feedback after Shaka's
  adversarial review requires re-validation and, when
  [review is required](settings.md#reviewrequired) without a waiver, a fresh Shaka
  review on the new head (ordinary non-instruction Markdown edits may reuse the earlier
  review).
- **Skip `/council` on small, low-risk changes.** Shaka's configured local reviewers
  and post-implementation checkpoint already cover routine fixes. Save three flagship
  delegates for architectural changes, tricky refactors, or high-risk code.
- **Hold the scope line.** Treat council scores as a signal for real bugs and design
  flaws, not a target to chase with speculative abstractions or redundant tests.
