# Replay the frozen public cases

Use [v2.jsonl](v2.jsonl) to compare rubric wording on past Shaka changes. It contains
all 111 PRs in the original sample (26 low, 25 medium, 60 high) and one separate
example, [#1815](https://github.com/shakacode/shaka/pull/1815). No sampled PR was
excluded. The numbers in the first 111 rows define the sample. The gaps between
numbers are outside it.

## Rebuild and preview without a reviewer

From the repository root, with the [installed helper](../../docs/manual-installation.md)
as an absolute path in `HELPER`, fetch the public heads once. Use a full clone.

```sh
git fetch --no-tags origin $(jq -r '"refs/pull/\(.pr)/head"' eval/risk-replay/v2.jsonl)
```

The remaining steps work offline. The [runner](README.md) at the time of this freeze
reads only the v1 risk manifest. Use a disposable local clone so v1 stays intact in
your checkout. Run this with the case files committed. Local cloning copies the Git
objects fetched above. Preview checks both fixtures per case and never signs in.
The model names below are placeholders.

```sh
(
  set -e
  scratch=$(mktemp -d)
  echo "Temporary directory $scratch"
  git clone --local --quiet . "$scratch/replay"
  mkdir -m 700 "$scratch/state"
  cd "$scratch/replay"
  ruby eval/risk-replay/build.rb eval/risk-replay/packets/v2
  cp eval/risk-replay/v2.jsonl eval/risk-replay/v1.jsonl
  eval/bin/review-replay --checkpoint-risk --preview --state "$scratch/state" \
    --helper "$HELPER" --reviewer openai/codex --criteria 5f79bed8c1d5020c63acfc3270cef52eec05b13d \
    --baseline-model baseline --candidate-model candidate
)
```

Expect 224 `fixture ready` lines. The combined manifest is for preview only.
Discard the temporary clone afterward.
The builder requires a new output directory. To check the packets alone, run
`bundle exec ruby -Itest test/evaluation_risk_cases_test.rb`. It needs no historical refs.

## What each arm sees

For each merged PR, read the final PR head and description, then use the installed
`shaka comments shakacode/shaka NUMBER --head FINAL_SHA --merged`. From the admitted
checkpoint comments, take the most recent non-superseded rating before merge.
Keep the raw risk marker and comment link in the scoring manifest. A headline can
reflect a path rule, and [#1655's checkpoint](https://github.com/shakacode/shaka/pull/1655#issuecomment-8021695860)
exists despite its description saying publication was pending. No maintainer reference
ratings have been supplied.

Freeze the full SHA in that checkpoint's head marker. Compute its Git merge base
with the first parent of the PR's merge on main. All 112 rated heads matched the
final PR refs. If they differ in a future sample, keep the rated commit and use
only evidence attributable to that revision. Exclude and record the PR if the
rating, commit, base or matching evidence cannot be recovered. A squash commit
can include unrelated work that landed meanwhile.

The [description excerpts](v2-descriptions.jsonl) freeze the public evidence as
reviewed on 2027-01-01 in Shaka's description fields. They keep the opening,
why, safeguard, scope, one check
and any reported verification gap. Some text is shortened or paraphrased to remove
links, identifiers, later results and operational details. Original checkpoint
inputs were unavailable. The excerpts can differ from what the reviewer saw.
Both arms get the same reconstruction, a shared audience and no repair history.

The builder selects those fields and checks each packet with Shaka's packet reader.
It expects reviewed excerpts, not arbitrary GitHub text. Before freezing a new set,
inspect the selected lines for answers, identities and later edits, including inside
otherwise permitted fields. Compare them with the risk bullets from every admitted
checkpoint, including superseded ones. For v2 we checked for complete bullets and
overlaps of eight consecutive words, ignoring case and punctuation. The tests pin
the resulting packet bytes and manifest. Keep later corrections in a new version.
Check reviewer transcripts for access to scoring material as in the [replay guide](README.md).

## Decide when to stop before running

Use the 86 original PRs whose numbers are not divisible by five for development.
Reserve the other 25 for a single evaluation after locking the wording. This spreads
the holdout across the sample without using ratings. Related PRs can cross the split.
Report #1815 separately because it changes the replay itself. Never tune on that
example or on the holdout.

For a phase preview, replace the `cp` line in a fresh disposable clone with the
following two lines. Set `phase` to `development`, `holdout` or `example`.
Expect 172, 50 or 2 fixture confirmations respectively. Use separate state
directories and keep the selected manifest unchanged through scoring.

```sh
phase=development
jq -c --arg phase "$phase" 'select(
  (if .pr == 1815 then "example" elif .pr % 5 == 0 then "holdout"
   else "development" end) == $phase
)' eval/risk-replay/v2.jsonl >eval/risk-replay/v1.jsonl
```

For a later, separately approved run, fix both arms, repeat count and cost ceiling
first. Stop on incomplete results or exhausted budget and report missing results
as unknown. I propose that maintainers check every downward move and every case
where `candidate_passes` exceeds `baseline_passes` at either threshold. Going from
one pass in three to three in three needs review even when `newly_passes` says no.
Stop before the holdout if any change would skip necessary review or remains
unresolved. Apply the rule once on the holdout. A failure there needs fresh cases
before another attempt. Report ratings and gate passes separately. No share of High
ratings counts as success. This sample cannot establish safety in other repositories.
