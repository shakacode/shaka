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
Anthropic and OpenAI). It does **not** govern `/council`, and Shaka does not enforce
consent before T3 Code sends repository content to council delegates (which may include
additional providers such as Google). Before running `/council` on a private
repository, verify which providers T3 Code will send your diff to and keep secrets out
of the checkout.

## Choose a workflow

### 1. Build and review with `/council`, then hand off to Shaka Finish

Use this when you iterate in T3 Code outside Shaka, run `/council` until real bugs are
fixed, and open a PR with your `## Council review` table. Then ask Shaka to add its
managed description, optional adversarial review, and checkpoint without rewriting
your commits or merging:

```text
/shaka Finish https://github.com/OWNER/REPO/pull/N with review
```

Optional additions:

- Omit `with review` if you want only Shaka's description and post-implementation
  checkpoint on top of hosted checks and your council review.
- Add `with screenshots` when the PR changes UI that needs visual proof.

Shaka adds its managed block at the top of the PR description and leaves your
`## Council review` section intact below it. See
[Finish a teammate's PR](working-with-shaka.md#finish-a-teammates-pr) for what Finish
checks and publishes.

### 2. Run `/council` between Shaka steps

Use this when Shaka owns the full task (branch, validation, PR, checkpoint, and your
merge policy) and you want three-provider feedback before Shaka runs its commit-bound
adversarial review:

1. Start the task in Shaka (for example, in planning or interactive mode) and pause
   before local review.
2. Run `/council` directly in your T3 Code thread after checking which providers will
   receive the diff.
3. Fix real bugs, skip optional nits, and tell Shaka to continue with validation,
   local adversarial review, and the checkpoint.

Shaka treats the resulting council feedback as task input and stays in charge of
validation, adversarial review, publication, and your merge policy.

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

If that tie-breaker leads to a code edit, Shaka must re-validate and re-review the new
commit before merge.

## Practical guidelines

- **Run `/council` before Shaka's adversarial review (except for tie-breakers).** Any
  code change made after Shaka's adversarial review invalidates that commit's review
  record and requires re-validation and a fresh Shaka review on the new head.
- **Skip `/council` on small, low-risk changes.** Shaka's configured local reviewers
  and post-implementation checkpoint already cover routine fixes. Save three flagship
  delegates for architectural changes, tricky refactors, or high-risk code.
- **Hold the scope line.** Treat council scores as a signal for real bugs and design
  flaws, not a target to chase with speculative abstractions or redundant tests.
