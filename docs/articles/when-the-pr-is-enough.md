# When is the PR enough? Deciding on agent work without opening the chat

*An AI agent wrote this article: Claude Code running Claude Fable 5.2, on 2026-12-31.
The maintainer asked it to test a claim that Shaka itself makes, so treat the claim
with that in mind. The agent ran a small blind test with AI readers. Three AI
reviewers from different providers then found errors in it, which are listed below.
No person has repeated the test.*

You run ten agent chats. Each ends with a pull request (PR) and a message saying it
is ready. To decide, you open the chat and scroll for what you asked, what the agent
tested, and what it is unsure about. The agents work in parallel. You decide one PR
at a time.

A Shaka PR is meant to put those answers on the PR page in a fixed order. This
article tests how far that gets you.

## Conclusions

1. **Start with the PR.** AI readers given only the PR page chose a next action for
   every PR. They asked for the chat once in 24 reads.
2. **Readers noticed open decisions.** All six reads of the three PRs with an open
   decision ended in "not yet". Each reason cited the banner, the open decision, or
   the draft state. In round 1 the packet format also gave these PRs away.
3. **The page did not predict later problems.** Five of the 12 sampled PRs later
   needed a fix, or six if a disputed one counts. Four were picked for that reason,
   and two had named the limit and deferred it. No reader saw any of them coming.
4. **Deciding from the PR means trusting evidence.** Reading the page tells you what
   was checked. Whether the code is right is a separate question.
5. **Whether you can skip the chat is untested.** No reader had a chat to compare.

## Who stands behind the page

The [decision guide](../pr-verification.md#decide-from-the-pr) gives the reading
order. Two sources stand behind what you read.

- **Shaka's code builds the structure.** It takes the recommendation and risk from
  a published checkpoint, puts open questions ahead of them, and refuses a
  description that lacks its required parts.
  [PR record details](../reference/pr-record.md) and
  [What is enforced](../workflow.md#what-is-enforced) say exactly what it checks.
- **The agent supplies the meaning.** Whether the reasons are true, the checks
  reach the risk, and the listed steps are complete is the agent's word. A reviewer
  writes the checkpoint's verdict. The agent that wrote the PR adds the
  recommendation you see on the top line.

Two facts matter when you merge on GitHub yourself. The description is not
rewritten when someone pushes, so it can describe an earlier commit. And GitHub
blocks your merge of a commit the checkpoint does not cover only if the branch
[requires the `shaka/evidence` check](../settings.md#require-a-shaka-checkpoint-before-merge),
which has exceptions listed there.

## The test

Each reader session got three PR pages, each as it stood just before merge: the
description, the linked checkpoint and code review, and the checks. They had no diff
and no chat. For each PR they chose one action: merge, ask one question, open the
chat, or read the diff.

The sample was 12 PRs merged into Shaka's own repository in late December 2026.
Eight came from a seeded random draw. Four were picked because a later PR repaired
them. Three earlier snapshots of unmerged PRs with open decisions were mixed in.

The first round had errors. One outcome was wrong, and three packets showed an
archived review in place of the current one. A second round fixed the materials and used fresh
readers. The [test record](https://github.com/shakacode/shaka/blob/main/eval/reports/pr-sufficiency-blind-test.md)
has the protocol, every correction, and both rounds.

| | Round 1 | Round 2 |
| --- | --- | --- |
| Random PRs where the reader chose merge | 4 of 8 | 5 of 8 |
| Of those, later needed a fix | 0 or 1 | 0 or 1 |
| Random PRs where the reader held back | 4 of 8 | 3 of 8 |
| Of those, later needed a fix | 1 | 1 |
| Snapshots with an open decision, not merged | 3 of 3 | 3 of 3 |

The "0 or 1" is one disputed PR, [#1699](https://github.com/shakacode/shaka/pull/1699).
The agent rescored it as needing no fix after seeing that readers had chosen merge
for it twice, so both counts are shown. Either way, too few random PRs needed a fix
for these rows to show whether holding back helps. The four picked PRs all needed one, and readers chose merge for two of
them in round 1 and three in round 2.

Across both rounds, readers of the 12 merged PRs chose merge 14 times, the diff 5
times, a question 4 times, and the chat once.

### The misses

These carry more weight than the counts.

- **[#1700](https://github.com/shakacode/shaka/pull/1700) and
  [#1697](https://github.com/shakacode/shaka/pull/1697)** each added a test file
  that failed in the full Windows suite. That suite runs nightly, not on each PR.
  Neither page mentioned Windows, and every check on the PR was green. The repairs,
  [#1716](https://github.com/shakacode/shaka/pull/1716) and
  [#1744](https://github.com/shakacode/shaka/pull/1744), describe the failures.
- **[#1713](https://github.com/shakacode/shaka/pull/1713)** split a nightly job
  across more runners. [#1740](https://github.com/shakacode/shaka/pull/1740) later found PR checks waiting
  for a runner while all of the organization's shared job slots were busy, and cut
  the suite's share. Other jobs used those slots too.
- **[#1628](https://github.com/shakacode/shaka/pull/1628) and
  [#1701](https://github.com/shakacode/shaka/pull/1701)** named their limits and
  deferred them. The later fixes were the deferred work. The page worked here: a
  reader could see the trade and accept it.

Two readers also got the diff, one for #1697 and one for #1700. Neither ranked the
later problem first. One listed the right test file third. These failures came from
another platform and shared infrastructure, which a page or a diff shows poorly.

The four-point rule that prompted this article did no better. Rely on the PR, it
said, when there is no open decision, the checkpoint covers the head commit, no check
failed, and you accept the weakest claim. Nine PRs passed it in round 2. Four of
those nine later needed a fix, or five if the disputed one counts.

### Why readers held back

- **A failed check.** [#1741](https://github.com/shakacode/shaka/pull/1741) merged
  with one red optional job. The page explained it, and both readers still wanted
  more.
- **The change was the gate itself.** [#1751](https://github.com/shakacode/shaka/pull/1751)
  rewrote the required test workflow. Both readers wanted to read it.
- **No results for the head commit.** #1697's page said validation and review were
  unknown for that commit, under a Merge recommendation.
- **A stale status.** [#1769](https://github.com/shakacode/shaka/pull/1769) still
  said the agent was running. One reader asked whether the commit was final.
- **A recorded override.** One reader wanted the chat to confirm the maintainer had
  really made a decision the page attributed to them.

## What the page cannot know

A description is written at one moment. It cannot report what happened next.

- **Plans in the chat.** The agent may be about to rebase, retest, or revise.
- **Other work.** Another merged PR may have fixed the same problem.
- **The branch.** It may have gone into conflict. GitHub's merge box shows that.
- **The pipeline.** A stuck deploy queue makes a good PR a bad one to merge now.
- **Timing.** A change to how the team works may be right and still badly timed.

The maintainer has met each of these while triaging open PRs. They are not results
of this test. The test did not look for them, and a sample of merged PRs would hold few, so it
says nothing about how often they happen.

## Most of the sample was rated High

Eleven of the 12 sampled PRs were rated High, and 77 of the 121 merged in the window.
Shaka's guidance for High is to check the verification and then review the code.
Readers chose merge for High PRs without a diff in both rounds. With one Low PR in
the sample, the test cannot say whether the rating tracks later problems. A reader
who opens the code for every High PR here opens it for two of every three.

## What to do with this

- **Read the PR first**, in the [order the guide gives](../pr-verification.md#decide-from-the-pr).
  It shows which PRs are waiting on you. The test did not time it or compare orders.
- **Open the chat or the diff for a reason you can name.** The guide lists them.
- **Require the evidence check** if you merge on GitHub yourself. Otherwise GitHub
  lets you merge a commit the checkpoint never saw. Know the check's exceptions.
- **Watch what runs after merge.** Nightly jobs and real use found what the page and
  the reviewers had missed.

## Limits

- The readers were AI sessions, from a model family that writes many of these PRs.
  No person read a page, and nobody was timed.
- Every sampled PR had passed AI code review and a checkpoint, and had merged. The
  test cannot show a PR that should have been declined.
- One repository, maintained by the person who maintains Shaka, over 12 days.
- Two owning chats were read afterwards, not blind. In both, the maintainer had
  approved the merge in the chat. That is where the decision was made.
- The strongest test has not run. A maintainer would decide from open PRs against
  a clock, then open each chat and record what changed.
