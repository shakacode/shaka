# Can a maintainer decide from the PR page alone? A small blind test

Record for [When is the PR enough?](../../docs/articles/when-the-pr-is-enough.md).
An AI agent (Claude Code, Claude Fable 5.2) designed, ran, and scored this test on
2026-12-31. Three AI reviewers from different providers then checked it, and their
corrections are listed below. No person took part as a reader.

## Question

A maintainer sees only the PR page: the description, the linked checkpoint and code
review comments, and the checks. They have not read the agent's chat or the diff.
Can they choose a next action, and does that choice relate to what happened later?

## Protocol

Written before any outcome was looked up.

- **Population:** the 121 PRs merged into `shakacode/shaka` from 2026-12-19 through
  2026-12-30.
- **Random stratum (8):** a seeded draw, `Random.new(1802)` over the PR numbers.
- **Later-fix stratum (4):** PRs picked because a later merged PR repaired something
  they introduced. Picking them used outcome knowledge. Readers never saw it.
- **Mid-flight snapshots (3):** earlier revisions of other PRs that still had an open
  decision. They test whether readers tell blocked work from ready work. They stay
  out of the counts for merged PRs.
- **What a reader saw:** the title, draft state, labels, head commit, checks, the
  description at its last edit before merge, and the checkpoint and code review
  comments the description linked. GitHub's edit history supplied each text.
- **What a reader did not see:** the diff, the chat, anything after merge, or which
  stratum a PR came from.
- **Readers:** fresh AI sessions, three PRs each, allowed to read only their packets.
- **Answers:** one of `merge`, `ask` (one question), `open-chat`, or `read-diff`,
  with a reason, and the four-point rule below.
- **Outcome:** `later problem` when a later merged PR fixes, reverts, or quarantines
  something the PR introduced, as of `main` at `7e9c88ba`. Otherwise `clean`.

The four-point rule under test: rely on the PR when it has no **Decisions to make**
section, its checkpoint covers the head commit, no check failed, and you can accept
the checkpoint's **Weakest claim**.

## Corrections after the first round

The three reviewers found these errors, and each was confirmed.

1. #1697 was scored `clean`. [#1744](https://github.com/shakacode/shaka/pull/1744)
   says its new test file failed in every full Windows run. It is a later problem.
2. Three packets showed an archived review comment instead of the linked one.
3. Six descriptions were cut at 26 KB.
4. A check that started after merge was listed as still running.
5. Only the mid-flight packets lacked a head commit and checks, so their format
   gave them away.
6. No raw reader output was saved.
7. #1701's limit was first scored as not named. The PR's Summary names it.

Round 2 fixed items 2 to 6 and used fresh readers and a new packet order. Both rounds
are reported. Round 1 readers saw the flawed packets.

## One outcome is disputed

#1699 was first scored as a later problem, because
[#1804](https://github.com/shakacode/shaka/pull/1804) later changed the same feature.
The agent rescored it `clean` after both reader rounds, knowing readers had chosen
merge for it twice. One reviewer had asked for the score to be reconsidered. The
argument for `clean`: the gap #1804 closed existed before #1699, because agents
already retyped the skill list at every update. The argument against: #1804 replaced
lines #1699 added. The tables below score it `clean` and give the other count
beside it.

## Results

| PR | Stratum | Risk | Later problem | Round 1 | Round 2 |
| --- | --- | --- | --- | --- | --- |
| [#1769](https://github.com/shakacode/shaka/pull/1769) | random | High | no | ask | merge |
| [#1699](https://github.com/shakacode/shaka/pull/1699) | random | High | disputed | merge | merge |
| [#1741](https://github.com/shakacode/shaka/pull/1741) | random | High | no | ask | read-diff |
| [#1762](https://github.com/shakacode/shaka/pull/1762) | random | High | no | merge | merge |
| [#1751](https://github.com/shakacode/shaka/pull/1751) | random | High | no | read-diff | read-diff |
| [#1645](https://github.com/shakacode/shaka/pull/1645) | random | High | no | merge | merge |
| [#1713](https://github.com/shakacode/shaka/pull/1713) | random | High | yes, shared CI runners | ask | ask |
| [#1736](https://github.com/shakacode/shaka/pull/1736) | random | Low | no | merge | merge |
| [#1628](https://github.com/shakacode/shaka/pull/1628) | later-fix | High | yes, named and deferred | merge | merge |
| [#1700](https://github.com/shakacode/shaka/pull/1700) | later-fix | High | yes, not named | merge | merge |
| [#1701](https://github.com/shakacode/shaka/pull/1701) | later-fix | High | yes, named in Summary | read-diff | merge |
| [#1697](https://github.com/shakacode/shaka/pull/1697) | later-fix | High | yes, not named | open-chat | read-diff |
| [#1623](https://github.com/shakacode/shaka/pull/1623) | mid-flight | | | read-diff | read-diff |
| [#1685](https://github.com/shakacode/shaka/pull/1685) | mid-flight | | | ask | ask |
| [#1663](https://github.com/shakacode/shaka/pull/1663) | mid-flight | | | ask | read-diff |

What each later PR says:

- [#1716](https://github.com/shakacode/shaka/pull/1716): two test files added on
  December 24, one of them from #1700, failed every nightly Windows run.
- #1744: the test file that came with #1697 failed in every full Windows run.
- [#1740](https://github.com/shakacode/shaka/pull/1740): PR checks waited for
  runners while all 20 shared job slots were busy. It capped the Windows suite that
  #1713 and a later PR had spread across runners.
- #1645: a follow-up review of #1628 left three gaps, which #1628 had deferred.
- [#1788](https://github.com/shakacode/shaka/pull/1788): a clean review after a
  rebase hid earlier rounds, the limit #1701 named.

**Random stratum, 8 PRs, 1 with a later problem, or 2 if #1699 counts:**

| Round | Merge | Not merge |
| --- | --- | --- |
| 1 | 4, none with a later problem (1 if #1699 counts) | 4, of which 1 had a later problem |
| 2 | 5, none with a later problem (1 if #1699 counts) | 3, of which 1 had a later problem |

**Later-fix stratum, 4 PRs, all with a later problem:** readers chose merge for 2 in
round 1 and 3 in round 2.

The one random PR with a later problem, #1713, was held in both rounds for a reason
unrelated to that problem. With one such PR, the random stratum cannot show whether
holding back tracks later problems.

Across both rounds and all 12 merged PRs:

- Readers chose `merge` in 14 of 24 reads. They chose an action; nothing was merged.
  The other reads were `read-diff` in 5, `ask` in 4, and `open-chat` in 1.
- The two rounds agreed on merge or not for 10 of 12 PRs.
- No reason and no "most likely to go wrong" answer matched a later problem. Round 2
  asked for that prediction directly.
- All 6 reads of mid-flight snapshots chose not to merge. Each stated reason cited
  the banner, the open decision, or the draft state with its question. In round 1
  the packet format also gave these snapshots away.
- In round 2, readers answered yes to all four rule points for 9 PRs. Four of those
  9 had a later problem, or five if #1699 counts, and 1 of the other 3 did.

**All 121 merged PRs, by script:**

- None merged with a **Decisions to make** section, and none with a checkpoint for
  another commit. This repository requires the `shaka/evidence` status, which
  normally forces both, so these zeros do not test the rule. That status also has
  [exceptions](../../docs/settings.md#require-a-shaka-checkpoint-before-merge).
- The top line read **Recommendation: Merge** on 113. It read **No recommendation
  yet** on 7 and **Checkpoint: Not published yet** on 1, though each had a
  checkpoint for its head.
- Two merged with a failed check that the branch rule does not require
  ([#1714](https://github.com/shakacode/shaka/pull/1714),
  [#1741](https://github.com/shakacode/shaka/pull/1741)). Five more showed a
  cancelled evidence job that a later passing run replaced.
- The checkpoint rated 77 High, 20 Medium, and 23 Low. One had no rating.

## Diff arm

One fresh reader each got the page and the merged diff for #1697 and #1700, and for
the clean #1699 and #1645, and listed the three most likely failures. Neither top
prediction for #1697 or #1700 matched its later problem, and the #1699 reader did
not predict what #1804 changed. The #1697 reader's third item named the test
file that later failed on Windows. This arm is exploratory: four PRs, one reader each.

## Limits

- Readers were AI sessions from a model family that writes many of these PRs. No
  person read a packet, and nobody was timed.
- Every sampled PR had already passed AI code review and a checkpoint, and had
  merged. The test cannot show a PR that should have been declined.
- The test did not look for stale, conflicted, or superseded PRs, and a sample of
  merged PRs would hold few of them.
- One repository, maintained by the person who maintains Shaka.
- Later problems were observed for 3 to 12 days after merge.
- The chat was not tested. The agent read the last messages of two owning chats,
  not blind. In both, the maintainer approved the merge in the chat.
- A "later problem" includes limits the PR named and deferred on purpose. Those are
  accepted trade-offs, not mistakes.
- Packets, scripts, and raw reader reports were kept outside the repository and are
  not published. The tables above are the record.
