# When is the PR enough? Choosing what to check next

You run ten agent chats. Each ends with a pull request (PR) and a message saying
it’s ready. Do you have to reopen ten chats to find out what you asked for,
what the agent tested and what still needs your judgment?

Start with the PR. On [#1697](https://github.com/shakacode/shaka/pull/1697), the
recommendation said **Merge**. Under **Verification**, the validation and review
line said **UNKNOWN**. A few lines later, the agent explained that the last local
review covered an older commit and hosted review covered the new one. Now you
have a specific question. What changed between those commits, and did the hosted
review cover it? You can start with the diff and the review on GitHub.

The [decision guide](../pr-verification.md#decide-from-the-pr) gives a reading
order. If you gave the agent newer instructions, open the chat. If the risk is
High, read the code. Deciding from the page alone means trusting the evidence
someone else gathered.

## What the record shows on #1697

In a blind test, one AI reader wanted the chat to confirm a decision on #1697.
That reader saw an archived review we included by mistake. A fresh reader saw
the corrected snapshot and wanted the diff. We can’t tell whether the extra
review affected the first choice.

Neither recorded answer mentioned the Windows failure. The PR added a test file that
failed in every full Windows run. [#1744](https://github.com/shakacode/shaka/pull/1744)
later put that file on the known-failures list. It still ran, but a failure
no longer failed the suite.

What could you check before merging? Open the review for the latest commit.
Look up the new test file in the checks. Did any job run it on Windows?
If the page doesn’t say, ask for that result. Even a reader we gave the diff
ranked two other concerns above the file and the nightly run.

## Who stands behind the page

- **Shaka's code builds the structure.** It puts open decisions first and
  requires **Intent** and **Verification**. It reads the recommendation from
  the published checkpoint and applies the repository’s risk rules to the rating.
  [PR record details](../reference/pr-record.md) and
  [What is enforced](../workflow.md#what-is-enforced) say exactly what it checks.
- **The agent supplies the meaning.** Whether the reasons are true, the checks
  reach the risk, and the listed steps are complete is the agent's word. A reviewer
  writes the checkpoint’s verdict. The task owner records a recommendation in
  that checkpoint. Shaka displays it in the description.

A description can lag behind the work. On [#1655](https://github.com/shakacode/shaka/pull/1655),
it still said **Checkpoint: Not published yet** when the PR merged. The
[checkpoint](https://github.com/shakacode/shaka/pull/1655#issuecomment-8021695860)
had been there for nearly three hours. A push can leave an old recommendation
on the page too. Compare commits before you rely on it. A failing
[`shaka/evidence` status](../settings.md#require-a-shaka-checkpoint-before-merge)
blocks a GitHub merge only when the branch requires it.

## What the test tells us

Shaka produces these PRs. Its maintainer commissioned the test, and an AI
agent using Claude Fable 5.2 ran it and wrote the first draft. Three AI reviewers
found errors. No human reader took the test or timed the reading order.

Fresh AI readers saw reconstructed PR pages for 12 merged Shaka PRs. We drew
eight at random and picked four while looking for later fixes. Readers chose
merge, ask one question, open the chat or read the diff. We repeated the test
with fresh readers after correcting the snapshots. Some reviews were still cut
short, and only summaries survive from the first round.

The only request for the chat came from the flawed #1697 snapshot. We never
showed readers the chats to see whether their decisions would change. No
recorded reason for holding a PR identified the problem we later counted.

Here’s what a maintainer could act on from the page.

- **A failed check.** [#1741](https://github.com/shakacode/shaka/pull/1741) merged
  with one red optional job. Its description named the failing test file from
  #1697. Both readers held back.
- **A change to the checks themselves.** [#1751](https://github.com/shakacode/shaka/pull/1751)
  rewrote the required test workflow. Both readers wanted to read it.
- **A known limit.** [#1701](https://github.com/shakacode/shaka/pull/1701) said
  review totals would start over after a rebase. A maintainer could weigh
  that trade-off before merging. [#1788](https://github.com/shakacode/shaka/pull/1788)
  later addressed it.

On [#1700](https://github.com/shakacode/shaka/pull/1700), the second reader
accepted the **Weakest claim** and saw a current checkpoint, no failed check
and no open decision. They chose merge and missed another Windows failure.
The [study record](https://github.com/shakacode/shaka/blob/main/eval/reports/pr-sufficiency-blind-test.md)
gives each decision, the counts, disputed outcomes and corrections.

## What the page cannot know

A description is written at one moment. It cannot report what happened next.

- **Plans in the chat.** The agent may be about to rebase, retest, or revise.
- **Other work.** Another merged PR may have fixed the same problem.
- **The branch.** It may have gone into conflict. GitHub's merge box shows that.
- **The pipeline.** A stuck deploy queue makes a good PR a bad one to merge now.
- **Timing.** A change to how the team works may be right and still badly timed.

These examples come from the maintainer’s experience triaging open PRs.
The test didn’t measure how often they happen.

## Try it on your next PR

Write down your next action and the line that led you there. Then open the chat.
Did you find a later instruction, a planned rebase or a decision that changes
your answer? Ask the agent to put that fact on the PR so the next reader sees it.

## Limits

- The readers were AI sessions, from a model family that writes many of these PRs.
  No person read a page, and nobody was timed.
- All but one of the 12 PRs were rated High. Some readers chose merge without
  seeing the diff.
- All 12 main cases had merged. We can’t tell how readers would handle a PR
  that the maintainer ultimately declined.
- One repository, maintained by the person who maintains Shaka, over 12 days.
- The agent checked excerpts from two chats after learning the outcomes.
- The strongest test has not run. A maintainer would decide from open PRs against
  a clock, then open each chat and record what changed.
