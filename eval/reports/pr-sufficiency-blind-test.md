# Can a maintainer decide from the PR page alone? A small blind test

Record for [When is the PR enough?](../../docs/articles/when-the-pr-is-enough.md).
An AI agent (Claude Code, Claude Fable 5.2) designed, ran, and scored this test on
January 1, 2027 UTC. Three AI reviewers from different providers then checked it, and their
corrections are listed below. No person took part as a reader.

## Question

A maintainer sees only the PR page: the description, the linked checkpoint and code
review comments, and the checks. They have not read the agent's chat or the diff.
Can they choose a next action, and does that choice relate to what happened later?

## Protocol

We set the sampling plan, questions and scoring rule before looking up outcomes.
We added a second round and a separate exercise with diffs after round 1.

- **Population** — GitHub returned 121 PRs for `repo:shakacode/shaka is:pr merged:2026-12-19..2026-12-30`.
- **Random draw** — With PR numbers in ascending order, Ruby’s
  `numbers.shuffle(random: Random.new(1802)).take(8)` gives the first eight rows below.
- **Later-fix cases** — We chose four while searching for repairs. We initially
  picked #1697 because of #1738, then judged #1738 an extension. Only after
  round 1 did we find the separate Windows problem in #1744.
- **Mid-flight snapshots (3):** earlier revisions of other PRs that still had an open
  decision. They test whether readers tell blocked work from ready work. They stay
  out of the counts for merged PRs.
- **Reconstruction** — We used GitHub edit history for the description and
  reports, and timeline events for labels and draft state where available.
  We aimed to show the last pre-merge state or the earlier open decision.
  The errors and omissions below limit how closely the packets match GitHub.
- **Withheld** — The diff, the chat, the outcome scores and the sampling group.
- **Readers:** fresh AI sessions, three PRs each, allowed to read only their packets.
- **Answers:** one of `merge`, `ask` (one question), `open-chat`, or `read-diff`,
  with a reason, and the four-point rule below.
- **Original scoring rule** — Look for a later PR, commit or issue attributing
  a defect or repair to the change. Exclude feature extensions. Count a merge
  choice as a miss if a repair followed. Count a hold as a catch only when its
  reason identified the later problem.
- **Reported outcomes** — We counted later fixes, reversions and quarantines
  through `7e9c88ba`, including work deliberately deferred. A “no” means we
  found no qualifying follow-up.

The four-point rule under test: rely on the PR when it has no **Decisions to make**
section, its checkpoint covers the head commit, no check failed, and you can accept
the checkpoint's **Weakest claim**.

## Corrections after the first round

The three reviewers found these errors, and each was confirmed.

1. #1697 was scored `clean`. [#1744](https://github.com/shakacode/shaka/pull/1744)
   says its new test file failed in every full Windows run. It is a later problem.
2. #1701 and #1663 showed archived reviews in place of the linked reviews.
   #1697 showed an archived review even though its description linked none.
3. We truncated six descriptions at 26,000 characters and all 14 available
   code reviews at 7,000 characters.
4. A check that started after merge was listed as still running.
5. Only the mid-flight packets lacked a head commit and checks, so their format
   gave them away.
6. No raw reader output was saved.
7. #1701's limit was first scored as not named. The PR's Summary names it.

Round 2 addressed items 2 to 6 with fresh readers and a new packet order.
It kept full descriptions but capped each linked comment at 14,000 characters,
cutting nine code reviews short. Readers also predicted a likely failure.
We could not reconstruct the live merge box. On #1623 the packet builder showed
an earlier successful job in place of a later cancellation. The separate
`shaka/evidence` status still showed failure, which the reader cited. Excluding
that snapshot leaves four holds in four reads of the other two open decisions.

## Two outcomes are disputed

#1699 was first scored as a later problem, because
[#1804](https://github.com/shakacode/shaka/pull/1804) later changed the same feature.
The agent rescored it `clean` after both reader rounds, knowing readers had chosen
merge for it twice. One reviewer had asked for the score to be reconsidered. The
argument for `clean`: the gap #1804 closed existed before #1699, because agents
already retyped the skill list at every update. The argument against: #1804 replaced
lines #1699 added.

We also counted #1713 because #1740 aimed to reduce pressure on shared runners.
#1713 used six runners. [#1725](https://github.com/shakacode/shaka/pull/1725)
raised that to eight before #1740 capped manual runs. #1740 doesn’t attribute
the queue to #1713. We show the count including both cases first and report
how excluding either or both changes it.

## Results

| PR | Stratum | Risk | Later problem | Round 1 | Round 2 |
| --- | --- | --- | --- | --- | --- |
| [#1769](https://github.com/shakacode/shaka/pull/1769) | random | High | no | ask | merge |
| [#1699](https://github.com/shakacode/shaka/pull/1699) | random | High | disputed | merge | merge |
| [#1741](https://github.com/shakacode/shaka/pull/1741) | random | High | no | ask | read-diff |
| [#1762](https://github.com/shakacode/shaka/pull/1762) | random | High | no | merge | merge |
| [#1751](https://github.com/shakacode/shaka/pull/1751) | random | High | no | read-diff | read-diff |
| [#1645](https://github.com/shakacode/shaka/pull/1645) | random | High | no | merge | merge |
| [#1713](https://github.com/shakacode/shaka/pull/1713) | random | High | disputed, shared CI runners | ask | ask |
| [#1736](https://github.com/shakacode/shaka/pull/1736) | random | Low | no | merge | merge |
| [#1628](https://github.com/shakacode/shaka/pull/1628) | later-fix | High | yes, named and deferred | merge | merge |
| [#1700](https://github.com/shakacode/shaka/pull/1700) | later-fix | High | yes, not named | merge | merge |
| [#1701](https://github.com/shakacode/shaka/pull/1701) | later-fix | High | yes, named in Summary | read-diff | merge |
| [#1697](https://github.com/shakacode/shaka/pull/1697) | later-fix | High | yes, not named | open-chat | read-diff |
| [#1623](https://github.com/shakacode/shaka/pull/1623) | mid-flight | | | read-diff | read-diff |
| [#1685](https://github.com/shakacode/shaka/pull/1685) | mid-flight | | | ask | ask |
| [#1663](https://github.com/shakacode/shaka/pull/1663) | mid-flight | | | ask | read-diff |

What each later PR says:

- [#1716](https://github.com/shakacode/shaka/pull/1716) split #1700’s test
  file and listed two of the three resulting files as known Windows failures.
  Its [checkpoint](https://github.com/shakacode/shaka/pull/1716#issuecomment-8064998015)
  puts 13 of the 22 tests in those two files.
- #1744: the test file that came with #1697 failed in every full Windows run.
- [#1740](https://github.com/shakacode/shaka/pull/1740): PR checks waited for
  runners while all 20 shared job slots were busy. It capped manual Windows
  runs at four slots and rescheduled the nightly run, which kept eight.
- #1645 closed the three gaps that #1628 had deferred. We found no later
  failure attributed to #1645. #1716 moved shared fixture code from #1645.
  [#1690](https://github.com/shakacode/shaka/pull/1690) listed 286 files with
  Windows failures, including one #1645 edited, without identifying which test
  in that file failed.
- [#1788](https://github.com/shakacode/shaka/pull/1788): a clean review after a
  rebase hid earlier rounds, the limit #1701 named.

**Random draw.** Counting both disputed cases gives two later problems
in eight PRs. Excluding either gives one, excluding both gives zero.
In both rounds the merge group included #1699 and the hold group included
#1713. Readers held #1713 for reasons unrelated to runner capacity.

**Four handpicked cases.** Two were deferred work and two were unexpected
Windows test failures. Readers chose merge for two cases in round 1 and three
in round 2.

Across both rounds and all 12 merged PRs:

- Readers chose `merge` in 14 of 24 reads. They chose an action; nothing was merged.
  The other reads were `read-diff` in 5, `ask` in 4, and `open-chat` in 1.
- The two rounds agreed on merge or not for 10 of 12 PRs.
- We found no match to a later problem in the first-round summaries or the
  second-round reasons and predictions. Only round 2 asked for a prediction.
- All 6 reads of the 3 mid-flight snapshots stopped short of merge. Each PR
  carried a warning. The first-round packet format also gave them away.
- In round 2, we counted 9 PRs with four yes answers. That includes #1713,
  whose reader accepted the timing claim but questioned coverage. Five of
  those 9 had a later problem counting both disputed cases, four excluding
  either and three excluding both (#1628, #1700 and #1701). One of the other
  three PRs had a later problem (#1697).

**All 121 merged PRs, by script:**

- We found no **Decisions to make** heading at merge. Each latest checkpoint
  matched the merge head. This repository requires `shaka/evidence`. Its
  [checks and exceptions](../../docs/settings.md#what-the-check-does-not-prove)
  limit what we can infer from these observations.
- The top line read **Recommendation: Merge** on 113. It read **No recommendation
  yet** on 7 and **Checkpoint: Not published yet** on 1, though each had a
  checkpoint for its head.
- Two merged with a failed check classed as optional under the branch rule
  observed on January 1, 2027
  ([#1714](https://github.com/shakacode/shaka/pull/1714),
  [#1741](https://github.com/shakacode/shaka/pull/1741)). Five others had a
  cancelled `shaka-evidence` job followed by a successful `shaka/evidence`
  commit status.
- Counting the **Risk** field in each latest pre-merge checkpoint gave 77 High,
  20 Medium and 24 Low. [#1655’s checkpoint](https://github.com/shakacode/shaka/pull/1655#issuecomment-8021695860)
  rated it Low while the description still said the checkpoint was unpublished.

## Diff arm

Two fresh readers each examined two pages with diffs and listed three likely
failures per PR. One read #1697 and #1645, the other #1700 and #1699. Neither top
prediction for #1697 or #1700 matched its later problem, and the #1699 reader did
not predict what #1804 changed. The #1697 reader's third item named the test
file that later failed on Windows. This arm is exploratory: four PRs, one reader each.

## Limits

- Readers were AI sessions from a model family that writes many of these PRs. No
  person read a packet, and nobody was timed.
- The 12 main cases all merged. The three additional snapshots capture open
  decisions on work that later merged too.
- The test did not look for stale, conflicted, or superseded PRs, and a sample of
  merged PRs would hold few of them.
- One repository, maintained by the person who maintains Shaka.
- The 12 main cases merged December 19–28 UTC. Follow-up ended January 1 UTC.
- Of nine cases selected for a chat comparison after round 1, the agent read
  the last eight messages for just two, knowing the outcomes.
- A “later problem” includes limits the PR named and deferred on purpose.
  We counted a documented deferral even when we couldn’t confirm whether
  the maintainer had explicitly accepted it.
- Packets, scripts, and raw reader reports were kept outside the repository and are
  not published. The tables above are the record.
