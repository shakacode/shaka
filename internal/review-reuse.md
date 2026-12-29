# When can one review serve two purposes?

On [PR #1776](https://github.com/shakacode/shaka/pull/1776), two local reviewers
and three advisory reviewers examined the final marker change at `0b1b7a58`.
[Hosted Claude](https://github.com/shakacode/shaka/pull/1776#issuecomment-8169392023)
also made a short pass. Could the advisory scores have replaced the two local reviews?
**No.** The scores alone establish neither what each reviewer received nor how the
owner handled each finding.

## A report that passes even after an edit

This shortened sample comes from the previous commit's
[second local report](https://github.com/shakacode/shaka/pull/1776#issuecomment-8169098998).
The findings are paraphrased. The last line is verbatim. This example carries no review credit.

```text
1. Defect claimed. A malformed compact request skips a diagnostic log entry.
2. Risk. A layout change could hide text in a compact preview.
REVIEWED c3c42bc0029f10e8a63997803acb5f32e5b60359 BY codex MODEL gpt-6.2-sol PROVIDER openai EFFORT medium FINDINGS 2
```

I replayed the published report and the sample with Shaka 1.1.1. To reproduce the
format check, save the sample as `sample.txt` outside the checkout and run

```sh
shaka review check --head c3c42bc0029f10e8a63997803acb5f32e5b60359 \
  --reviewer codex/gpt-6.2-sol --report sample.txt
```

| Offline input | Observed result | What a maintainer can conclude |
| --- | --- | --- |
| Published report or sample | Exit 0, `reported`, `host_report`, `cli_invocation_verified: false` | The closing line matches. |
| Same file checked against final head `0b1b7a587f4f15e7591a53cd69106df87eed1f31` | Exit 1, `not_completed` | The earlier review misses the changed code. |
| Expect a different model or change the provider to `anthropic` | Exit 1, `not_completed` | The claimed identity must match the expected one. |
| Replace both findings with “No issues found.” and keep the last line | Exit 0, `reported` | An edit before intake can contradict the count. |
| Identical copy from a simulated unknown source | Exit 0, `reported` | A file has no authenticated author. |

The source check comes first. I read the public review through `shaka comments`
with the final PR head and `--merged`. For live work, compare the original output
from the selected session with its assignment, trusted criteria, repository, base,
full head and diff. Check who ran it, independence from implementation, and timing
before push. A trusted publisher can quote someone else. Give a report no
credit if you cannot recover a trusted, unedited original.

In a clean checkout of `c3c42bc0`, I used its parent as base and settings from
`a3311643`. In separate offline ledgers, `review check --ledger` recorded the
original, sample, edited and unknown-source copies as host reports. None of
these replays earned credit for a new review. On the sample, `review record`
refused an empty findings list and accepted two dismissals with notes.
The owner still has to check the reasons against the evidence.

- For finding 1 (`F50`), the owner compared both CLIs. Both rejected malformed input
  before dispatch. The base logged an unknown command. No valid writer lost a record.
- Both reviewers reported the layout risk (`F7`). The owner recorded it once and
  cited the agreed limits on excerpts, warnings and links to the source.

The [retention tests](../test/local_review_retention_test.rb) detected a changed
stored copy even with an intact closing line. That check protects the copy after
recording. The [author tests](../test/comment_author_types_test.rb) withheld
untrusted public prose. Neither safeguard authenticates an arbitrary file.

## Choose the review before work starts

For [#1784](https://github.com/shakacode/shaka/issues/1784), use the existing
routes and defer a general report importer. Under [R17 and R18](requirements.md),
a team can avoid a second launch when it accepts Shaka's review as its own.

- **Before push.** For a supported reviewer, use `shaka reviewer` and
  `review run` with the trusted criteria. Prefer a different provider. Keep
  required coverage and consent. The helper checks CLI completion and the
  report. If no listed reviewer can run, the [fallback procedure](../skills/shaka/references/review.md#choose-a-local-reviewer)
  allows the implementation model in a fresh host session. With
  `review.local_excluded_paths` set, the agent must ask before starting it.
  The session can read excluded files. An unrelated prior run has no automatic
  substitution path.
- **Formal T3 council.** When requested up front and eligible,
  [`with council`](../docs/t3-review-council.md) replaces the local batch.
  Fresh delegates cover at least two providers and all required providers.
  Use `review check --ledger` for each original report and `review record`
  for the whole batch. If the council fails, the [recovery procedure](../skills/shaka/references/council-review.md)
  allows offering configured reviewers only when no council report was recorded.
  Shaka cannot verify the delegates' execution. Hosted Claude still runs in full.
  Separate `/council` advice stays advisory.
- **CI only.** Hosted Claude skips drafts. [Other workflows](../skills/shaka/references/review.md#review-before-staged-hosted-ci)
  may review drafts. A configured CI report can meet the later
  [CI wait](../docs/settings.md#reviewci_review_wait). Check the trusted workflow,
  execution result, expected author, run time, exact head and posted findings.
  [Workflow tests](../test/review_workflow_test.rb) rejected successful execution
  without a report, old reports, other authors and wrong heads. A job name or green
  check is insufficient. Substituting this review for pre-push review would change
  R17. A reviewer that starts only once the PR is ready also misses the
  review deadline for an interactive draft.

Triage each problem once, preserve open findings, fix defects and validate and
review affected changes again. Publish the review history after push. Keep the
checkpoint, configured CI waits, GitHub checks, approvals, thread resolution and
merge authority intact. Neither [`review.required: none`](../docs/settings.md#reviewrequired)
nor a merge waiver supplies pre-push review.

## Count starts separately from cost

**Zero demonstrated runs saved on #1776.** Its
[31 advisory rounds](https://github.com/shakacode/shaka/pull/1776#council-review)
list 31 distinct revision labels and 93 scores. Those scores do not establish
93 paid starts or 31 redundant panels. Earlier commits were consolidated.
On one unchanged head, if a team would otherwise run three eligible delegates
plus two equivalent local reviewers, choosing a formal council up front takes
five planned starts to three. That saves two local starts, with no hosted run
removed. A CI-only report saves zero pre-push starts.

The PR's usage table estimates $137.45 overall, including $5.86 for 31 Anthropic
review records and $11.18 for 33 Sol review records ($17.04 combined).
The linked local review shows $1.28 for four completions on the last two heads.
I matched all four to the archived review records by commit, reviewer and
amount. Adding them again would double count them. Usage is partial. Separate council and
hosted costs, actual charges and dollar savings are unknown.

**Stop optional panels when there is no specific unresolved question.** Round 29
caught a failing guard that scoped tests missed. Round 30 checked the fix.
Round 31 followed a CodeQL-driven change. A score target would miss that context.
For another advisory pass, name the changed behavior or disagreement and the
decision the answer could change. Otherwise stop. If repairs stall, reassess the
approach and limits before another batch. Required reviews and unresolved defects
still block progress.

Revisit importing reports when a team can show a duplicate launch on the same
diff and supply a trusted original with comparable coverage and traceable
dispositions. Until then, an importer would add source and edit checks without
a demonstrated saving.
