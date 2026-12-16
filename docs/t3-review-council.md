# Use T3 Code's review council with Shaka

T3 Code's review council (`/council`) and Shaka's local adversarial review catch
different problems. Use `/council` when you want fast, parallel feedback from three
flagship providers on design, scope, and code quality. Use Shaka's local adversarial
review and checkpoint to verify the final committed diff and produce the evidence
required for merge.

## How the two reviews complement each other

| | T3 Code review council (`/council`) | Shaka local adversarial review |
| --- | --- | --- |
| **How it runs** | Starts three read-only delegates in parallel (one flagship model per provider, such as Claude, Codex, and Gemini) | Runs the repository's configured CLI reviewers against a clean committed head |
| **What it gives you** | Fast three-provider breadth, design and scope critique, and round-by-round scores out of 10 | Commit-bound defect, risk, and nit findings in a review ledger and `# Local Adversarial Review` comment |
| **When it helps most** | Stress-testing a plan or tricky diff early, spotting blind spots, or breaking a tie across providers | Checking the committed head for regressions, edge cases, contract mismatches, and merge readiness |
| **Counts for `shaka/evidence` or merge gates?** | No — advisory input only | Yes — satisfies repository provider coverage, feeds the checkpoint, and backs `shaka/evidence` |
| **Where results appear on the PR** | `## Council review` table outside Shaka's managed block | `# Local Adversarial Review` comment and Shaka's managed PR description |

Shaka's code checks only its own commit-bound validation, review attestations, and
checkpoint when assessing merge readiness and `shaka/evidence`. Council feedback is
advisory task input, and Shaka preserves sections outside its managed PR description
markers (`<!-- shaka:begin -->` and `<!-- shaka:end -->`) so a `## Council review`
table stays intact.

## Choose a workflow

### 1. Run `/council` before Shaka's adversarial review inside a Shaka task

Use this when Shaka owns the full task (branch, validation, PR, checkpoint, and your
merge choice) and the change is big enough to benefit from a three-provider check
before Shaka runs its commit-bound review:

```text
/shaka Deliver https://github.com/OWNER/REPO/issues/N
Before running Shaka's local adversarial review, run /council across Claude, Codex, and Gemini to check the approach and diff. Fix real bugs, skip optional nits, and then continue Shaka's validation, adversarial review, and checkpoint
```

Naming `/council` and its providers in your prompt authorizes the parallel delegates
for that step. Shaka treats the council output as task input, keeps control of
validation, adversarial review, publication, and your merge policy, and lists
`council` under **Skills used** when the agent reports it.

### 2. Build and polish with `/council`, then hand off to Shaka Finish

Use this when you iterate in T3 Code outside Shaka, converge with `/council` until
real bugs are fixed, and open a PR with your `## Council review` table. Ask Shaka to
add its PR description, adversarial review, and checkpoint without rewriting your
commits or merging:

```text
/shaka Finish https://github.com/OWNER/REPO/pull/N with review
```

Optional additions:

- Omit `with review` if you want only Shaka's description and post-implementation
  checkpoint on top of hosted checks and your council review.
- Add `with screenshots` when the PR changes UI that needs visual proof.

Shaka writes its own managed block above or beside your `## Council review` section
and leaves your table intact. See [Finish a teammate's PR](working-with-shaka.md#finish-a-teammates-pr)
for what Finish checks and publishes.

### 3. Use `/council` for early design review or tie-breaking

For a risky architecture change, run `/council` on the plan before writing code:

```text
/shaka Plan https://github.com/OWNER/REPO/issues/N
Run /council on the plan across Claude, Codex, and Gemini before I approve implementation
```

When Shaka's configured local reviewers disagree on a finding, use `/council` to get
a third provider's view without changing repository reviewer settings:

```text
Run /council on this diff to break the tie between the Claude and Codex findings. Summarize where all three providers agree and recommend the smallest fix
```

## Avoid paying twice for reviews

- **Run `/council` before Shaka's adversarial review, not after.** Any code edit made
  after Shaka's adversarial review is clean forces Shaka to re-validate and re-review
  the new commit. Settling approach and design with `/council` first usually lets
  Shaka's adversarial review finish in one clean round.
- **Skip `/council` on small, low-risk changes.** Shaka's configured local reviewers
  and post-implementation checkpoint already cover routine fixes. Save three flagship
  delegates for design decisions, cross-cutting refactors, or high-risk changes.
- **Fight scope creep.** Use `/council` scores to surface real bugs and structural
  flaws, not to chase a 10/10 by adding speculative abstractions or redundant tests.
- **Keep reviewer consent in mind.** Sending repository diffs to external providers
  still follows your [review consent](coding-agents.md#give-consent-once) and privacy
  rules; keep secrets out of the checkout.
