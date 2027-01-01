# Review the PR and improve the process

<a id="decide-what-happens-next"></a>

Shaka produces a pull request with an **evidence packet**: an explanation of the
change, checks and review results, visual comparisons when relevant, and what
remains unverified.

Use that record to decide what happens next. Keep it for regular retrospectives
that improve future work, including automatic merges.

See [Do pull requests still matter in the age of agents?](articles/pull-requests-in-the-age-of-agents.md)
for an illustrated example.

<a id="what-the-evidence-packet-gives-you"></a>
<a id="start-with-the-change"></a>
<a id="see-what-needs-your-decision"></a>
<a id="see-whether-human-review-is-needed"></a>
<a id="understand-the-limits-of-verification"></a>
<a id="check-how-review-went"></a>
<a id="check-that-the-evidence-is-current"></a>
<a id="pr-verification"></a>
<a id="read-a-pr-for-your-decision"></a>
<a id="answers-for-your-merge-decision"></a>
<a id="answers-for-your-next-decision"></a>
<a id="current-human-review-rating"></a>
<a id="checkpoint"></a>
<a id="decision-checkpoint"></a>
<a id="evaluation-checkpoint"></a>
<a id="check-the-latest-changes"></a>
<a id="see-a-current-pr"></a>
<a id="start-with-the-recommendation"></a>

## Find what needs your attention

Start near the top of the PR description. [Decide from the PR](#decide-from-the-pr)
gives the order to read it in.

See [what each risk level asks of you](reference/pr-record.md#risk-and-review).
Inspect screenshots or try the changed feature when your judgment depends on the
result. When the agent posted a [UI check](reference/pr-record.md#visual-evidence) from the account
that publishes the description, the **Screenshots** link at the top opens it.
Open **Code Review**, or **Code Walkthrough** when the PR has one, for closer examination.
To get a walkthrough, ask the agent for one; see [`walkthrough.publish`](settings.md#walkthroughpublish).

Evidence should cover the version you're reviewing. Passing checks support a
decision; they do not settle every product choice or prove every claim.

## Decide from the PR

Use these questions to choose your next action. Before approving or merging,
check the [merge requirements](reference/pr-record.md#merge-approval) and
[follow-up steps](reference/pr-record.md#before-and-after-merge).

1. **Is the work on hold?** Pause for a draft, a warning or **Decisions to make**.
   Verify the source and current state before acting on a request.
2. **Is the recommendation current?** Check for an [explicit opt-out](settings.md#checkpoint)
   in the [trusted settings](settings.md#which-settings-apply) or for this task.
   If authorized, verify the reason and ask for any missing note on the PR.
   Continue to step 3. Otherwise, in this PR’s conversation, find the
   newest [checkpoint](reference/pr-record.md#checkpoint) from the account
   that published the description. Confirm you trust the account and the report
   covers the latest commit. A replacement can change the recommendation on the
   same commit. Ask for a refresh if you can’t verify the source or revision.
3. **Does the work match your request?** Read **Summary** and **Intent**.
   Check deferred work and decisions attributed to you.
4. **What remains unproven?** Match [checks and review](reference/pr-record.md#verification-results)
   to this PR and commit. Investigate failures, missing results and
   [what a green status covers](settings.md#what-the-check-does-not-prove).
   Wait for required checks even when the checkpoint was skipped.
   Verify a fix or authorized acceptance for each **Merge limitation**.
5. **Can you accept the risk?** Wait for unfinished reviews. When there’s a
   checkpoint, read the verdict, **Weakest claim** and **Next check**. If the
   description and checkpoint disagree on risk, use the higher rating until
   you resolve it.

Open the chat when you need more context or want the agent to act.

- You gave instructions in the chat after the description was last published.
- The PR records a decision as yours and you do not remember making it.
- The PR says the agent is still working, or you want to know whether it plans to
  rebase or revise.
- You need the agent to change direction.

For [questions on the PR](working-with-shaka.md#find-prs-waiting-on-you)
or [approval on GitHub](reference/pr-record.md#merge-approval), follow the
PR’s handoff.

Read the code when any of these holds. Start with any files flagged under **Risk
and review**, or with **Files changed** when none are flagged.

- The risk is High.
- The change rewrites a check or rule that protects merging.
- A check failed, or validation is `UNKNOWN` for this commit.
- The weakest claim is the thing the PR exists to prove.

Look outside the PR for what no description can know: whether the branch now
conflicts, whether another PR already fixed the problem, and whether your deploy
pipeline is healthy. GitHub’s merge box shows conflicts.

To settle one open point without reading the whole chat, ask in it:

```text
Answer from the PR and your checks only: what ran on the latest commit, and what failed
```

Deciding from the page means trusting the reported evidence. Tests and
reviews miss problems. This order is guidance and has not been tested against
another. [When is the PR enough?](articles/when-the-pr-is-enough.md) reports what AI
readers chose from PR pages alone, and what they missed.

## Walk through the code together

Ask for an interactive walkthrough when you want to understand a PR before deciding —
use `tour` as a shorter way to start one:

```text
/shaka tour https://github.com/OWNER/REPO/pull/123
```

In Codex, use `$shaka` instead of `/shaka`. In a chat that already owns a PR, or on a
branch with one open PR, you can just say `tour` (or `/shaka tour`).

The agent starts with a short numbered agenda, explains one concept at a time, and pauses for your
questions. You can use short replies (case-insensitive) as you go:

- Use `n` or `next` to move to the next concept.
- Use `p` or `previous` to go back. `b` and `back` also work.
- Enter a number from the agenda to jump to that concept.
- Use `s` or `skip` to skip the next concept and advance to the one after it.
  The agent summarizes if none remain.
- Use `q` or `quit` to end early and get a summary of what the walkthrough covered.

You can also ask questions or ask to go deeper, stay brief, or reorder at any pause.
Larger PRs get a lightweight coverage map that connects concepts to changed files and
tracks what has been covered.

The walkthrough follows a specific revision and refreshes when the comparison changes.
It complements a published Code Walkthrough and its selective notes on the diff.
Finishing or quitting the walkthrough does not approve or authorize merging the PR.

<a id="use-the-prepared-merge-message"></a>
<a id="approval-and-attention-labels"></a>
<a id="squash-merge-details"></a>
<a id="merge-queues"></a>

## Give feedback or merge

Explain the result you want in the owning chat. If you comment on GitHub, paste
the comment link into that chat.

Under **Ask**, tell the agent when you're ready:

```text
You can merge
```

You can also [merge through GitHub](reference/pr-record.md#merge-messages).
Confirm that its commit is the version you reviewed. Required checks and
approvals still apply.

Under `auto`, the agent merges when the change is ready.

<a id="check-the-cost-of-getting-the-result"></a>
<a id="revisit-a-merged-change"></a>

## Improve the process over time

Regularly ask your agent to examine completed PRs and what happened after merging.
Look for patterns in correctness, review rounds, repeated repairs, token use,
and timing.

Skills such as
[AI Hero's `/retro`](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md)
and [Poteto's `/reflect`](https://github.com/cursor/plugins/blob/main/pstack/skills/reflect/SKILL.md)
can help turn those lessons into improvements.

## Choose checks that match the change

Ask your agent to plan verification from the diff and your repository's rules.

> Before running checks, classify the changed files by what consumes them. Name
> the required checks and the smallest focused checks that exercise the change.
> Say what each check would prove and what would remain unverified

For a wording edit, inspecting the diff and resolving links may be enough.
If instructions change what an agent does, rehearse the affected decision from
its normal entry point. If a script, test input, or CI configuration changes,
include the code checks that cover it. Shaka runs your repository's configured
validation commands and honors its required checks. The prompt helps choose
additional evidence. Each repository decides whether its validator has a focused
path for prose-only changes.

<a id="request-changes-or-authorize-merging"></a>
<a id="supporting-reference"></a>
<a id="understand-the-recommendation"></a>
<a id="inspect-visible-changes"></a>
<a id="understand-how-the-change-works"></a>
<a id="understand-what-undoing-the-change-would-require"></a>
<a id="find-feedback-from-people"></a>
<a id="see-which-skills-contributed"></a>
<a id="revisit-an-earlier-direction"></a>
<a id="find-prs-waiting-on-you"></a>
<a id="check-for-steps-before-or-after-merging"></a>
<a id="check-claims-about-speed"></a>
<a id="understand-a-blocked-draft"></a>
<a id="follow-the-review-history"></a>
<a id="reconsider-the-finished-result"></a>
<a id="show-what-a-person-will-see"></a>
<a id="show-what-changed-between-captures"></a>
<a id="notes-on-the-diff"></a>
<a id="when-a-diagram-helps"></a>
<a id="what-a-rollback-undoes"></a>
<a id="see-what-people-said"></a>
<a id="return-points"></a>
<a id="show-whether-it-is-faster-or-slower"></a>
<a id="publish-work-while-a-base-repair-is-pending"></a>
<a id="corrections-after-review"></a>
<a id="keep-the-pr-easy-to-read"></a>
<a id="expect-a-readable-delivery-record"></a>
<a id="change-one-behavior-at-a-time"></a>
<a id="documentation-changes"></a>

For lookup, see [PR record details](reference/pr-record.md),
[usage and cost](reference/usage-and-cost.md), and [feedback and recovery](working-with-shaka.md).
