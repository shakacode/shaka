# Review with a council in T3 Code

A council asks reviewers from several AI companies to check the same change. In T3 Code
you can use one in two ways:

- **`$shaka TASK with council`** makes the council Shaka's own review. The reports count
  toward merge, so you don't pay for a council and a separate Shaka review.
- **`$council`** gives you quick advice on a plan or an unfinished diff. It is a separate skill
  you install, and Shaka never counts its scores as review evidence.

<a id="how-the-two-reviews-complement-each-other"></a>

## Compare the two

| | `with council` in a Shaka task | The separate `$council` skill |
| --- | --- | --- |
| **Use it when** | You want several companies to review the finished commit | You want early feedback on a plan or tricky diff, or a tie-breaker |
| **What reviewers get** | Shaka's review prompt, your trusted `AGENTS.md` criteria, the PR description, earlier findings, and the diff | Whatever the council skill sends |
| **What you get** | Defects, risks, and nits that your agent checks and resolves | Feedback and a score out of 10 |
| **Counts toward merge** | Yes, for the reviewed commit | No |
| **Where to find the original results** | The `# Local Adversarial Review` comment, labeled as reviews Shaka did not launch | The `## Council review` score table stays outside Shaka's part of the description |

For either route, look under **Risk and review** for the council type, the commit it
reviewed, the result and any gaps. Your agent explains the findings under **Verification**.
For a formal council, open the review link to see which reports count toward merge.

The Council estimate is part of the PR total. To recover it, your agent can use
`shaka usage publish --council` with a private list of delegate runs. This reads
local T3 metadata with `sqlite3` in read-only mode and checks for a single turn
in the matching Codex, Claude Code or Antigravity session. If T3's storage format
changes or a session is ambiguous, expect a partial estimate or `UNKNOWN`.
The PR shows which providers are missing.

When switching machines or reverting Shaka, ask your agent to refresh the PR
with a version that supports `--council`. Older versions can count a response
twice when a previous estimate already includes it.

For what an agent merge checks, see [review settings](settings.md#reviewrequired). A person who
clicks **Merge** on GitHub skips those checks unless you
[require a Shaka checkpoint](settings.md#require-a-shaka-checkpoint-before-merge).

## Make the council Shaka's review

Add `with council` to your task:

```text
$shaka https://github.com/OWNER/REPO/issues/N with council
```

In Antigravity, use `/` instead of `$` in the prompts on this page. See
[why T3 Code uses `$`](coding-agents.md#start-shaka-in-t3-code).

You can name the models, such as `with council of Claude Opus and GPT Sol`. Otherwise your agent
picks one model from each of at least two companies.

Your agent:

1. Asks for your consent, naming each company and any service that passes the request along,
   unless you already saved consent that covers T3 delegates.
2. Commits the change, then starts one T3 delegate per company in its own worktree.
3. Waits for every report, checks each finding, and fixes real problems in one batch.
4. Reviews the new commit with a new council if it changed anything.
5. Publishes the reports on the PR and names any reviewer that failed.

You can open each delegate's thread in T3 Code to watch it or ask it questions.

### What you give up

The council replaces your configured reviewers for that commit. Compared with reviews Shaka
launches itself:

- Shaka can't confirm which model wrote a report. The PR comment says Shaka didn't launch the reviewer.
- Delegates are told not to edit, commit, or push, but nothing stops them. T3 Code has no
  read-only mode, so a delegate can also read other files on your machine.
- No Shaka command caps a council's cost or counts failed reviewers. Your agent is told to follow your
  limits. [`review.local_max_rounds`](settings.md#reviewlocal_max_rounds) still caps the commits
  reviewed. Token use may show as `UNKNOWN`.

Because Shaka can't confirm a council's Claude review, the
[hosted Claude review](settings.md#hosted-claude-review) still runs in full.

Ask for the council when you start the task. If Shaka's own reviewers already checked the work, your
agent keeps using them, because switching could hide a finding that is still open. To continue in a
new chat, use the prompt under WIP Details on the PR; it repeats `with council`.

Your agent won't start a council for a PR from a fork, or when your settings list
[`review.local_excluded_paths`](settings.md#reviewlocal_excluded_paths). It offers your
configured reviewers instead.

<a id="check-provider-privacy-before-running-council"></a>

## Check provider privacy

Saved consent that names only the Claude and Codex command-line tools doesn't cover T3 delegates,
so your agent asks before a `with council` review. To be asked only once, add T3 delegates and their
companies to your [saved consent](reference/reviewer-setup.md#give-consent-once). Name any service
that passes the request along: Grok can run through Cursor, so both xAI and Cursor receive it. Keep
secrets out of the checkout.

For the separate `$council` skill, Shaka doesn't check consent. Before you run it, find out which
providers T3 Code will call, whether they can write files, and what files, uncommitted edits, and
thread context they can see. Use it only on material you may share with every one of them.

<a id="choose-a-workflow"></a>

## Use `$council` for advice

<a id="1-build-and-review-with-council-then-hand-off-to-shaka-finish"></a>

<a id="1-build-and-review-with-council-then-ask-for-a-shaka-polish"></a>

### Build and review with `$council`, then ask for a Shaka polish

When you work outside Shaka, ask the agent that will open the PR to track costs
before the first round. A later polish can carry the original estimate but can't
recover the delegate list from scores.

```text
Keep a private list of child thread and run IDs, providers, rounds and reviewed commits.
When you open the PR, follow Shaka's “Report Council costs” procedure in council-summary.md.
Publish the returned usage and advisory summary in Shaka's description before polish.
Name any missing providers
```

Run `$council` until real bugs are fixed. Keep the `## Council review` score table
and reviewed commit SHA outside Shaka's section. Check that the PR shows the
Council subtotal or explains what is missing. Then ask Shaka to polish it
without rewriting your commits or merging.

```text
$shaka polish https://github.com/OWNER/REPO/pull/N with review
```

Optional changes:

- Omit `with review` to skip Shaka's local adversarial review and publish Shaka's
  description and checkpoint on top of hosted checks (if a
  later agent merge requires review, it will still need a posted Shaka review or a
  waiver). On a writable same-repository PR, a polish can still push an ordinary fix
  commit if a hosted check fails or the polish demonstrates a defect, and then re-run on
  the new head.
- Add `with screenshots` when the PR changes UI that needs visual proof.

Shaka leaves your `## Council review` section intact outside its managed markers. See
[Polish a teammate's PR](working-with-shaka.md#polish-a-teammates-pr) for what a polish
checks and publishes.

#### Pass along findings that the scores leave out

The score table alone can't tell Shaka which bugs the reviewers found.
Include the findings and reviewed commit in your `$shaka polish` request or your
initial task for Shaka in T3. For example, you could add the following.

```text
The council reviewed abc1234. We fixed duplicate emails on double-click.
Reviewers disagreed about whether retries can still send two emails.
Check both on the current commit
```

You can use the feedback without running another council round. In **Verification**,
look below **Validation and review** for a summary like this one.

> **Advisory council on `abc1234`.** The council caught duplicate emails.
> A guard against double-clicks passed its test on `def5678`. The council hasn't reviewed that commit.
> We declined a second warning because the form already shows one. We still need to test retries.
> Cost is partial because Claude usage is missing.

Scores alone tell you neither what changed nor whether a reviewer checked the latest commit.

<a id="2-use-council-on-a-plan-or-as-a-tie-breaker"></a>

### Use `$council` on a plan or as a tie-breaker

To stress-test a risky design before writing code, start with Shaka's planning-only
mode and run `$council` on the resulting plan before approving implementation:

```text
$shaka Plan https://github.com/OWNER/REPO/issues/N
Planning only
```

After Shaka returns the plan, run `$council` on it in T3 Code, resolve any structural
issues, and reply to Shaka with your approved plan.

If Shaka's configured local reviewers later disagree on a finding, run `$council` to
get a third provider's perspective without changing repository settings:

```text
$council Break the tie between the Claude and Codex findings on this diff. Summarize where all three providers agree and recommend the smallest fix
```

## Practical guidelines

- **Run `$council` before Shaka's adversarial review (except for tie-breakers).** In a
  Shaka-owned task, a meaningful fix committed after Shaka's adversarial review
  triggers fresh validation and pre-push local review on the new head (see
  [review settings](settings.md#reviewrequired) for exceptions). A polish instead pushes
  any fix first, then starts again on the new head, reviewing it only if you asked.
- **Skip either council on small, low-risk changes.** Shaka's configured local reviewers
  and post-implementation checkpoint already cover routine fixes. Save a council of
  flagship models for architectural changes, tricky refactors, or high-risk code.
- **Hold the scope line.** Treat council scores as a signal for real bugs and design
  flaws, not a target to chase with speculative abstractions or redundant tests.
