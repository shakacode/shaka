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

## What readers missed

In a blind test, one AI reader wanted the chat to confirm a decision on #1697.
That reader saw an archived review we included by mistake. A fresh reader saw
the corrected snapshot and wanted the diff. Neither anticipated the Windows
failure. We can’t tell whether the extra review affected the first choice.

That was the only request for the chat in 24 reads of 12 merged PRs. Readers
had to pick one action. We never showed them the chats to see if their choices
changed. Three extra snapshots carried **Not ready to merge** warnings. All six
reads stopped short of merge. Other clues included failed checks and, in the
first round, a distinctive packet format.

*Shaka produces these PRs. Its maintainer commissioned the test, and an AI
agent using Claude Fable 5.2 ran it and wrote the first draft. Three AI reviewers
found errors. No human reader took the test or timed the reading order.*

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

## The test

Each of five fresh AI sessions per round got three reconstructed snapshots,
with the description, checks and excerpts from linked reports where available.
Readers saw neither the diff nor the chat. They chose merge, ask one question,
open the chat or read the diff.

Eight PRs came from a seeded random draw of Shaka’s December 19–30, 2026 merges.
We chose four more while looking for later fixes and mixed in three earlier
snapshots of other PRs with open decisions.

Three first-round packets showed archived reviews. Six descriptions and all
14 available code reviews were cut short. We rebuilt the packets for fresh
readers. Round two kept the full descriptions but still cut nine reviews short.
The [test record](https://github.com/shakacode/shaka/blob/main/eval/reports/pr-sufficiency-blind-test.md)
gives each decision and the scoring changes.

| Reader’s choice | Round 1 | Round 2 |
| --- | --- | --- |
| Merge, random draw | 4 of 8 | 5 of 8 |
| Merge, handpicked cases | 2 of 4 | 3 of 4 |
| Hold, open decisions | 3 of 3 | 3 of 3 |

Across the 12 merged PRs, readers chose merge 14 times, the diff 5 times,
a question 4 times and the chat once. No recorded reason for holding a PR
identified the problem we later counted.

Both possible problems in the random draw are disputed. Readers chose merge
twice for [#1699](https://github.com/shakacode/shaka/pull/1699). After seeing
those choices, the agent reconsidered whether a follow-up fixed a defect or
extended the feature. Readers held #1713 twice, but responsibility for a
later slowdown is unclear. That leaves zero to two problems in eight PRs,
too few to tell whether holding back helped.

### What turned up after merge

- **[#1700](https://github.com/shakacode/shaka/pull/1700) and
  [#1697](https://github.com/shakacode/shaka/pull/1697)** each added a test file
  that failed in the full Windows suite. Neither snapshot showed a failed
  check. [#1716](https://github.com/shakacode/shaka/pull/1716) split #1700’s
  test file in three. Two went on the known-failures list, so 13 of 22 tests
  could fail without turning the Windows run red.
  [#1744](https://github.com/shakacode/shaka/pull/1744) quarantined
  the test file from #1697. It still ran, but a failure no longer failed the suite.
- **[#1713](https://github.com/shakacode/shaka/pull/1713)** split the Windows
  suite across six runners. [#1725](https://github.com/shakacode/shaka/pull/1725)
  raised that to eight. After PR checks queued up, [#1740](https://github.com/shakacode/shaka/pull/1740)
  capped manual runs at four slots and moved the eight-slot nightly run to a
  quieter hour. Other jobs shared those slots too.
- **[#1628](https://github.com/shakacode/shaka/pull/1628) and
  [#1701](https://github.com/shakacode/shaka/pull/1701)** named their limits and
  deferred them. For example, #1701 said review totals would start over after
  a rebase. [#1788](https://github.com/shakacode/shaka/pull/1788) later addressed
  that limit. A reader could weigh that trade-off before merging.

In a separate exercise, two readers saw diffs as well. Neither ranked the
Windows failure first for #1697 or #1700. The #1697 reader’s third concern
named the right file and the nightly run.

Three of the 12 PRs showed both **Merge** and **Merge limitations**. On #1697
the limitation explained the gap in local review. On #1628 it recorded an
accepted gap and deferred work. On #1713 it warned about existing test failures.
Check what the maintainer agreed to before treating a limitation as settled.

In round 2, readers marked nine PRs as meeting the proposed rule. They had no
open decision, a current checkpoint, no failed check and a **Weakest claim**
the reader accepted. On #1713 the reader accepted the timing claim but still
questioned test coverage. Five had a later problem if we count both disputed
cases. Excluding both leaves the two deferrals and #1700’s Windows failure. We
deliberately included known problems, so these counts can’t estimate your odds.

### Why readers held back

- **A failed check.** [#1741](https://github.com/shakacode/shaka/pull/1741) merged
  with one red optional job. Its description named the failing test file from
  #1697. Both readers held back.
- **The change was the gate itself.** [#1751](https://github.com/shakacode/shaka/pull/1751)
  rewrote the required test workflow. Both readers wanted to read it.
- **Incomplete evidence.** #1697’s local review covered an earlier commit.
- **A stale status.** [#1769](https://github.com/shakacode/shaka/pull/1769) still
  said the agent was running. The first-round notes record a question about
  whether the commit was final.
- **A recorded override.** One reader wanted the chat to confirm the maintainer had
  really made a decision the page attributed to them.

## What the page cannot know

A description is written at one moment. It cannot report what happened next.

- **Plans in the chat.** The agent may be about to rebase, retest, or revise.
- **Other work.** Another merged PR may have fixed the same problem.
- **The branch.** It may have gone into conflict. GitHub's merge box shows that.
- **The pipeline.** A stuck deploy queue makes a good PR a bad one to merge now.
- **Timing.** A change to how the team works may be right and still badly timed.

These examples come from the maintainer’s experience triaging open PRs.
The test didn’t measure how often they happen.

## Most of the sample was rated High

Eleven of the 12 sampled PRs were rated High, and 77 of the 121 merged in the window.
Shaka's guidance for High is to check the verification and then review the code.
Readers chose merge without a diff in 12 of 22 reads of High PRs. Those choices
departed from the guidance. With one Low PR in the sample, the test cannot say
whether the rating tracks later problems.

## Try it on your next PR

Write down your next action and the line that led you there. Then open the chat.
Did you find a later instruction, a planned rebase or a decision that changes
your answer? Ask the agent to put that fact on the PR so the next reader sees it.

## Limits

- The readers were AI sessions, from a model family that writes many of these PRs.
  No person read a page, and nobody was timed.
- All 12 main cases had merged. We can’t tell how readers would handle a PR
  that the maintainer ultimately declined.
- One repository, maintained by the person who maintains Shaka, over 12 days.
- The agent checked excerpts from two chats after learning the outcomes.
- The strongest test has not run. A maintainer would decide from open PRs against
  a clock, then open each chat and record what changed.
