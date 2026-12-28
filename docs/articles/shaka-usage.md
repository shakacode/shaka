# Counting the tokens behind Shaka 1.0

[Back to the story](building-shaka.md)

The release went out on December 21, 2026, Hawaii time. The accounting snapshot extends five days further. By December 26, 1,162 of the 1,259 PRs in our export had merged. We included open and closed work too. Spending a day on an idea and closing the PR still uses tokens.

## What the records say

We found structured usage on 959 PRs. Those records give us an estimated **48.07 billion tokens** and **about $17,380** at the API prices available in the reports. I sometimes take a while to add prices for new models. Some rows have only a partial price, and others have none. Actual usage extends beyond the reports. Most of the work ran on flat-rate subscriptions, so these dollars are a way to compare workloads. They tell you very little about our bill.

![Five largest model rows by tracked tokens. Opus 5.5 accounts for 27.54 billion, followed by GPT 6.1 Sol at 7.43 billion.](../img/launch-models.png)

[Download the per-model counts and estimates](https://github.com/shakacode/shaka/blob/main/docs/articles/shaka-models.csv). We grouped Gemini effort levels and normalized model names. Empty dollar fields mean the price was unavailable. Some hosts omitted token counts. The totals and individual counters round independently.

## How we counted

We read descriptions and up to 100 comments per PR, including archived usage records. One PR exceeded that comment cap. Early work without structured records falls outside this count. The [usage guide](https://github.com/shakacode/shaka/blob/v1.0.0/docs/reference/usage-and-cost.md) explains the host differences.

1. We extracted 93,817 records, including repeated snapshots. We skipped 79 without response IDs and excluded a sample labeled Illustrative. We matched IDs within each host, preferring priced records and larger response sets. That left 204,396 host and ID pairs. Some hosts aggregate whole sessions, so these aren’t 204,396 individual model calls.
2. For 11 partially overlapping sets, we multiplied the reported totals by the fraction of IDs we hadn’t counted. This assumes equal usage within each set. Multi-model records give us column totals without a reliable count of responses per model.
3. We separated cache reads from input where hosts include them. We counted 46.810B cache reads, 0.553B writes, 0.560B other input and 0.143B output. Reads account for **97.7% of recorded input** including writes. That measures token volume. We don’t know how many requests hit the cache. We didn’t add reasoning separately, so hosts that report it outside output may be understated.
4. We used recorded USD estimates, retaining the priced portion of partially priced rows. Reprocessing those values added about $849 to the original estimate after deduplication and example cleanup. We didn’t reprice historical runs at today’s rates or extrapolate an uncached bill.

![Review accounted for 11.4% of recorded API-equivalent dollars. Claude Code accounted for 70.1% across roles.](../img/launch-roles.png)

The review category includes local and hosted review. We can’t isolate the extra cost of adding a second reviewer.

Among 938 PRs allocated a positive estimate, the median was $10.56 and the 90th percentile was $43. Shared work goes to the first retained record, which can shift costs between PRs. Other hosts include Antigravity, Cursor, Pi, OpenRouter and OpenCode. Unpriced work contributes no dollars to these shares.

## Why we left v0 out

Our earlier Codex sessions sometimes included history copied from a parent session. We couldn’t reliably tell which calls were unique across forks, so we left the earlier projects out of both totals.

## How we counted reviewer overlap

We refreshed review comments separately from the December 26 usage snapshot. The new export covers Shaka PRs opened from September 19, 2026 UTC through [PR #1760](https://github.com/shakacode/shaka/pull/1760) on December 28 UTC. We read all comment pages, excluded Dependabot, and included open and closed PRs.

We used the local review comments’ finding details and execution tables. Of 1,138 PRs, 847 had at least one such comment with both Claude and Codex on a common commit. We kept a defect row only if it named a reporter and its last recorded commit appeared under both tools in that comment. That left 1,960 of 2,165 rows. We combined identical titles within a PR and took the union of the credited reviewers, leaving 1,921 reports on 418 PRs.

| PR opening dates (UTC) | Claude only | Both | Codex only | Reports |
| --- | ---: | ---: | ---: | ---: |
| Sep 19–Oct 17 | 44 | 22 | 37 | 103 |
| Oct 18–Dec 28 (partial) | 264 | 290 | 1,264 | 1,818 |
| Full window | 308 | 312 | 1,301 | 1,921 |

The [original study](review-process-study.md) reported 102 in the first window. Our fresh export and paired-commit rule give 103. We can’t attribute the one-report difference to a specific edit. We used the refreshed method for both rows.

One comment on [PR #1694](https://github.com/shakacode/shaka/pull/1694) labels reports supplied by the host. Shaka didn’t launch those reviewers and couldn’t confirm their identities. Excluding comments with that label leaves 309 shared credits in 1,913 reports on 417 PRs, still about one in six.

A credit can carry over from a previous round. Matching titles can merge different problems or split one problem across several titles. This measures overlap in recorded credit, without independently confirming defects or controlling for model versions, prompts or reviewer settings.

## Three other samples


- **Timing.** All 149 PRs with timing comments opened December 1–26, 2026 (UTC). Each had a waiting row. We kept the 37 values below 1% in the lowest group. The middle observation was 55%. On 47 PRs the share was at least 90%. The [timing measure](https://github.com/shakacode/shaka/blob/v1.0.0/docs/reference/timings.md) includes recorded waits for chat replies and can include time before a PR opens. It measures elapsed time, not labor.
- **Review.** The [September 19–October 17 study](https://github.com/shakacode/shaka/blob/v1.0.0/docs/articles/review-process-study.md) analyzed 350 PRs. Reviewers classified the findings. Of 111 attested hosted Claude runs, 95 reported nothing. The study didn’t measure how many findings local review prevented.
- **Human feedback.** The [September 21–October 20 study](https://github.com/shakacode/shaka/blob/v1.0.0/docs/articles/one-shot-pr-study.md) compared content at readiness and merge and looked for human feedback on GitHub and in chat. Approvals didn’t count. Four PRs with human comments merged unchanged. These agent-written studies describe one repository and one team’s habits.
