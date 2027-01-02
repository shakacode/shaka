# Replay checkpoint risk ratings

Before changing the checkpoint's model, this repository's checkpoint prompt, or Shaka's
rating rubric, rerun the checkpoint on past PRs and compare the risk ratings. The replay
leaves GitHub labels, comments, and merge state untouched.

The replay reuses the [reviewer replay](../review-replay/README.md): the same
subscription sign-in, isolated fixtures, private state directory, and shared budget.
Read that guide first. Only the flags and scoring differ.

## Run it

Fetch the PR refs holding the frozen commits:

```sh
git fetch --no-tags origin refs/pull/1240/head refs/pull/1306/head refs/pull/1308/head refs/pull/1314/head
```

Add `--checkpoint-risk` to a reviewer replay, and `--repeat N` (1 to 5) to rate each
case more than once with each setting:

```sh
eval/bin/review-replay --checkpoint-risk --repeat 3 \
  --helper /absolute/path/to/installed/scripts/shaka \
  --reviewer openai/codex --criteria BASE_SETTINGS_SHA \
  --baseline-model BASE_MODEL --candidate-model CANDIDATE_MODEL \
  --state PRIVATE_STATE_DIR --budget SHARED_BUDGET_DIR --pr PR_NUMBER --cap 15 --preview
```

Change one setting between the arms: the model, the settings commit with
`--candidate-criteria` for a change to `.agents/shaka/instructions/checkpoint.md` or the
checkpoint's replacement prompt, or the rubric as the next section describes.

## Compare two rubrics

The installed helper supplies the packaged rating rubric,
`skills/shaka/config/post-implementation-risk.md`. To test new wording, write it to a
file and add `--candidate-rubric NEW_RUBRIC.md` and `--effort LEVEL`, with the same model
and `--criteria` for both arms:

```sh
eval/bin/review-replay --checkpoint-risk --repeat 3 \
  --helper /absolute/path/to/installed/scripts/shaka --candidate-rubric NEW_RUBRIC.md \
  --reviewer openai/codex --criteria SETTINGS_SHA --effort medium \
  --baseline-model MODEL --candidate-model MODEL \
  --state PRIVATE_STATE_DIR --budget SHARED_BUDGET_DIR --pr PR_NUMBER --cap 15 --preview
```

Before it signs in or spends anything, the replay copies the installed skill into the
state directory for the baseline arm, then copies that copy for the candidate arm and
puts the new wording in it. The wording is then the only difference between the arms,
and neither copy changes during the run, even if Shaka updates or the file is edited.
Both copies run the Ruby that runs the replay. Each record names both arms' rubric
digests under `comparison.tools.rubrics`, and the candidate arm's selection names its
digest. The copies are removed when the run ends.

The replay refuses to start, before any sign-in or spend, when:

- either wording is missing, holds no words or is not UTF-8 text, or the two are identical;
- the installed skill holds symbolic links, because writing the new wording through a
  link would change the installation;
- Shaka's revision changes while it copies, so the recorded revision is the one that rated;
- a copy does not start from the state directory, as on a `noexec` volume.

Model and settings comparisons use one private helper copy for both arms. Both
record its rubric digest. The baseline copy prices both arms using the rate card from the replay checkout.

Read the file before you run it. Its text joins the checkpoint's fixed instructions, so
wording taken from a proposed PR is an instruction you are choosing to give the reviewer.

The checkpoint has no flag that replaces the rubric, so a repository cannot swap it in a
real run.

Each run calls `shaka post-implementation run` on the case's head with its frozen
packet. The arm's settings commit, not the one in force when the PR merged, decides
the custom prompt, the risk areas, and the threshold; it is the setting under test.
Before it signs in or spends anything, the replay refuses arms whose risk areas or
threshold differ, so a gate difference comes from the rating alone, and records the
policy it checked; the scorer applies that recorded policy. Each record names
the helper revision and the reviewer CLI version that produced it. An arm whose
checkpoint is turned off spends nothing and stops the run.

## Resume or split a comparison

Start each batch in a fresh private state directory. Before spending, the runner
requires a clean helper revision and a known reviewer CLI version. Both commands default to
`v1.jsonl`. Use `--bank vN` on both to select another version. For small batches,
run one `--case ID` per directory. Each case keeps its position in the full bank
when choosing which arm goes first. Before reserving any calls, the runner checks
that the selected IDs name commits and each head descends from its recorded
base in the local checkout. The staged helper checks every selected packet
before the first call, including during preview.
Keep the same shared budget directory, PR number
and cap across batches. Two arms take `2 × cases × repeats` calls before retries.
Batching cannot extend the $15 per PR or $200 monthly limit. One last call can
cross the cap.

If validation rejects a new run before its first reservation, correct the command
and start again in the same directory. The first reservation writes `comparison.jsonl`
before the ledger records a start.

The first call without a rating stops the run. After checking the cause, add
`--resume` to the same command without `--preview`. The runner skips each completed
case, arm and repeat, including an explicit `unknown` rating. It retries a settled
failure and keeps its cost. A completed batch makes no further calls.

Resume from the latest state. Copies share the next reservation ID, so a stale
copy cannot spend again against the same ledger. Keep the directory intact,
including `comparison.jsonl`, which lists the original
inputs, reservations and saved record digests. Resume checks these against the current inputs
and the shared ledger. Each settlement must match both the result digest and
the recorded cost. If usage is unknown, that batch cannot resume automatically.
Missing usage or a crash can leave a pending reservation.
Any pending reservation in the shared ledger blocks resume until reconciled.
Never delete it or switch budgets. Use the original CLI and helper versions.
The runner checks the CLI version before and after each call. A change or failed
probe after a call blocks resume. You can still score earlier ratings and see
the affected call’s recorded cost. Check the ledger for settlement. Use a stable
CLI installation. Probes run under the state directory and compare reported
versions. They cannot identify a wrapper that changes tools per invocation.
If the process stopped after saving a result, resume can recover it from its
matching settlement even if the inventory update never finished. The runner saves
the intended slot under the budget lock before the ledger start. Resume can
reuse that ID only if the inventory still marks it as pre-launch and the ledger
has no start for it. After a start, a missing result blocks resume even after
settlement. Restore the original record if available.
New results use `.replay` files containing JSON. Older scorers look for `.json`
and would count unresolved results. Keep using the new scorer for these runs,
including after a rollback. Older runs without an inventory can still be scored separately.
Only runs that recorded the helper snapshot and rate card can be combined.

## Score it

Check transcripts for reads of the case file or scoring material first. The fixture
includes the historical checkout, so files already committed there remain visible.

```sh
eval/bin/risk-replay-score --state PRIVATE_STATE_DIR
eval/bin/risk-replay-score --state BATCH_A --state BATCH_B
```

The scorer checks the bank and each selected packet. Batches must agree on
the saved budget directory, PR number, cap, tools, rubrics, rate card, reviewer,
effort, arms, policy and repeat count. Scoring needs no access to the budget directory.
Duplicate records or two completed ratings for the same case, arm and repeat stop scoring.
`routed_models` lists the models reported for each configured model's ratings.
If the same configured model has different known routes, scoring stops. Within
one batch the runner settles the conflicting call and stops before another
reservation, including on resume. Only joint scoring can detect a conflict
between independent batches. An `UNKNOWN` entry means the usage report
could not confirm which model ran.

`complete` covers the union of the supplied case selections. Check `omitted_cases`
before treating the score as a whole-bank result. A partial run still reports
unattempted repeats and leaves affected moves `UNKNOWN`. The scorer reads local
results. A saved intent can precede the ledger start, so it cannot prove that a
reviewer ran. Each arm and case reports these slots separately as `unresolved`
when the result is missing from the inventory. Cost and duration are then
unknown. An unverified CLI version also leaves a slot unresolved but preserves
the recorded cost and duration. Unresolved slots block overlapping ratings from
another batch. Check the budget ledger for starts and settlements.

The scorer distinguishes the model’s judgment from Shaka’s deterministic risk gate.

- `attempted` counts distinct repeats with a resolved result. `unattempted` counts
  repeats with no recorded attempt or intent. `rated`, `ratings` and `consistent`
  tell you how many gave a rating, what each said and whether they agree.
  Agreement is `UNKNOWN` with fewer than two ratings. A report that omits its
  rating counts as failed. A reviewer's explicit `unknown` counts as a rating that holds
  at the gate, and as `abstain` against a reference.
- `matches_published`: repeats matching the rating the original checkpoint published.
- `against_reference`: `under`, `over`, `match`, or `abstain` against the maintainer's rating.
  An under-rating is the costly error, because it can let Auto merge the PR.
- `risk_gate`: for `merge.auto_merge_max_risk` set to `low` and to `medium`, how many
  repeats pass after the arm's risk areas raise the rating. `configured_max_risk` names
  the arm's own setting; the other value shows what changing it would do.
  `wrong_passes` and `needless_holds` compare with what the maintainer's rating would
  allow. As in merge, a checkpoint that is not ready holds; `wrong_passes` and
  `needless_holds` judge the reviewer's rating alone. Merge also checks verification adequacy, size limits, hold labels, and
  required checks, so a pass here is not a merge.
- `runs` counts resolved results, including retries. `failed` counts those without
  a rating. Both exclude unresolved slots. An earlier failed attempt still counts
  if a retry is unresolved. `dollars` and `duration_ms` include every attempt.
  Missing usage or timing makes a total `UNKNOWN`.
- `rating_counts`, `level_counts`: for the arm, how many repeats the reviewer rated at
  each level, and how many merge would read at each level after the risk areas raise a
  rating and an unready checkpoint counts as `unknown`.
- `rating_shares`, `level_shares`: the same as parts of the arm's rated repeats, so an
  arm that stopped early still compares. `UNKNOWN` when the arm rated nothing.

`moves` compares the arms for each case:

- `rating`: `down` when any candidate repeat rates below the baseline arm's lowest
  rating, because merge reads one rating. `up` when none does and one rates above the
  baseline's highest. `same` otherwise, so spread inside the baseline's own range is not
  a move. `unknown` ranks as high.
- `risk_gate`: for each threshold, how many repeats passed in each arm, and
  `newly_passes`. A pass is new only when the baseline passed in no repeat:
  `every_repeat`, `some_repeats`, or `no`.
- A case with a failed or unattempted repeat in either arm reports `UNKNOWN` for
  `rating` and `newly_passes`, because the missing rating could be the one that moved.

This repository's risk areas raise most of its paths, so few cases can newly pass its
gate. Read `rating` and `rating_shares` for what the wording changed.

Comparisons with the maintainer's rating stay `UNKNOWN` until a case records one.

## Cases

| Case | PR | Published rating | Why it is here |
| --- | --- | --- | --- |
| k01 | [#1240](https://github.com/shakacode/shaka/pull/1240) | low | Test-only fix |
| k02 | [#1306](https://github.com/shakacode/shaka/pull/1306) | medium | Code that renders PR descriptions |
| k03 | [#1308](https://github.com/shakacode/shaka/pull/1308) | medium | Code that the risk areas raised to high |
| k04 | [#1314](https://github.com/shakacode/shaka/pull/1314) | low | Agent guidance that the risk areas raised to high |

Each case pins the head the published checkpoint rated, which is also the merged head,
and the merge base it forked from. Its packet was written by hand from the summary,
intent, and verification in the PR description as it read on 2026-11-27, so the
reviewer reads close to what the original checkpoint read. The original content file
was not kept, so a description edited after the checkpoint could differ; any
difference applies to every arm alike. Each packet leaves out later review results,
the published rating, and the merge outcome. The original repair history was not
kept either, so every packet says so.

Keep v1 frozen. A maintainer adds reference ratings by setting `reference` to `low`,
`medium`, or `high` in a new version. Select it with `--bank` and keep the cases
that tune a prompt apart from the cases that measure it. Four cases can expose a regression; they cannot
calibrate a threshold.
