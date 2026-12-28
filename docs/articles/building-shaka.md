# We built Shaka with Shaka. Here’s what 48 billion tracked tokens taught us.

*Justin Gordon · ShakaCode · Shaka 1.0*

One of my favorite lines in a pull request starts with **“Not verified.”**

We were trying to upgrade the way we ran coding agents on React on Rails. The preview came back with 87 blockers. One of the things our tool had trouble with was a closing square bracket followed by an opening parenthesis.

You might recognize `](` from a Markdown link like `[docs](guide.md)`. Our path checker could read straight across that boundary, treating part of the link text and its destination as one path.

[Shaka PR #850](https://github.com/shakacode/shaka/pull/850) fixed four kinds of false alarms. The agent ran the preview again on the same React on Rails commit. The count dropped from 87 to 52. Tests passed. Claude and Codex reviewed the change. Then came the line I wanted to see.

> **Not verified:** The upgrade was previewed on react_on_rails, not applied there; the conversion PR will apply it.

I could decide whether to merge the fix. I still had a separate decision to make about upgrading React on Rails. How often does your coding agent say “done” and leave you to figure out which of those two things it means?

## The 25 minutes that ended v0

I’d spent about a year trying to get agents to deliver PRs I could review without reconstructing the entire chat.

I call everything before Shaka **v0**. We started in 2025 by sharing prompts and scripts. Someone would improve a command in one repository and the other copies would fall behind. By the summer of 2026 we’d built a shared workflow and a system for coordinating multiple agents. An agent could claim work, renew its claim and leave a record for the next agent.

All perfectly reasonable things to do if you have a fleet of agents. I was stuck trying to get one agent to fix one bug.

On September 13, Hawaii time, I opened [an issue proposing a reset](https://github.com/shakacode/agent-workflows/issues/850). Twenty-five minutes later we created the new repository. We left the coordination database behind. GitHub already had a place for the change, the discussion, the checks and the decision to merge.

We called the new skill `$aw`, briefly tried `sw`, then [renamed it Shaka](https://github.com/shakacode/shaka/pull/29). On December 21, 99 days after the first commit, we shipped [Shaka 1.0](https://github.com/shakacode/shaka/releases/tag/v1.0.0). By then, 1,093 pull requests had merged.

## Why does a skill need 62,030 lines of Ruby?

Suppose an agent runs the tests, then fixes a bug a reviewer found and pushes a new commit. You open the PR. Which version passed?

I could keep adding reminders to the prompt. Or I could have Ruby compare the commit attached to the evidence with the one you’re about to merge.

That’s how we ended up with 62,030 lines of Ruby in the skill and 114,446 lines of Ruby tests in the repo at 1.0. The agent calls an internal command-line tool to do the bookkeeping. You give it one instruction, like `/shaka Fix search when the query contains an apostrophe`. In Codex, use `$shaka`.

The chart runs five days past the December 21 release, to the [December 26 snapshot](https://github.com/shakacode/shaka/tree/e96722d1).

![Ruby code and tests from September 14 to December 26. Five days after release, the skill contained 63,490 Ruby lines and the tests contained 118,511.](../img/launch-growth.png)

We used Shaka to build Shaka. That left us with something I hadn’t had with our collection of prompts. I could go back through the PRs and ask what the reviewers actually contributed.

## Would you pay for a second reviewer?

In our [first four weeks of review](review-process-study.md), Claude and Codex reported 102 defects between them. They agreed on 22. I wanted to know if that small overlap would hold up once we had shipped 1.0.

We went back through the local reviews on Shaka PRs opened from September 19 through the morning of December 28 UTC. This time we required a review table listing both tools on the commit where the finding was last recorded.

![Claude alone was credited on 308 defect reports, both on 312 and Codex alone on 1,301.](../img/launch-review.png)

**Only about one in six reports credited both reviewers.** The number that convinced me to keep both was 308. Even though Codex appeared on far more reports, dropping Claude would have left 308 reports with no other reviewer credited.

Would all 308 have turned into bugs? I doubt it. These are [reports counted within each PR](shaka-usage.md#how-we-counted-reviewer-overlap), including ones we dismissed. The models and prompts changed over time. The two reviewers can describe the same bug differently, and we have no way to count what both missed.

There’s a downside to asking for another pass. Remember that Markdown link? [Seven findings](https://github.com/shakacode/shaka/blob/v1.0.0/docs/articles/review-signal-study.md) concerned that one path check. Two that we examined required a directory name that itself looked like a link. At some point I have to ask how likely anyone is to name a directory that way.

For a substantial change, I want a second reviewer. For a seventh comment about a bracket, I want someone to make a decision.

## Where I still got involved

In a [separate study of 309 merged PRs](https://github.com/shakacode/shaka/blob/v1.0.0/docs/articles/one-shot-pr-study.md), 201 went from ready to merged unchanged with no human feedback on GitHub. We had chat logs for 136 of those 201. In seven, I asked for more work and the agent opened a follow-up issue or PR. On 28, the agent made changes after a bot flagged something. Another 15 changed for other reasons, including merge conflicts.

Of the 65 PRs with recorded human feedback, 64 touched documentation or instructions for agents. Those files came up a lot to begin with, in 231 of 309 PRs. What surprised me was the flip side. **Of the 78 PRs that touched neither, only one drew recorded human feedback.** It changed Shaka’s own settings.

I find that funny. I started with a pile of instructions for agents. A year later, the part I’m still getting involved in is writing instructions for agents.

## The reviewers caught a bug in this article, too

Through December 26, we counted about **48 billion tokens** in Shaka’s structured PR records. About 46.8 billion were reads from the prompt cache. An agent reading the same context ten times can contribute ten times to that number.

The first draft said the median PR spent 84% of its time waiting on a person. During review we discovered that the script could read `1%` but skipped `<1%`. It quietly threw out 37 observations with the smallest waiting shares. Across all 149 PRs with timings, opened December 1–26 UTC, the median share of recorded time was **55%**.

Then Claude Opus spotted a second bug. Our parser knew how to read a dollar amount until the word “partial” appeared next to it. We’d dropped roughly $850 in known estimates.

[The accounting notes](shaka-usage.md) show the models, pricing gaps and why I left v0 out of the headline. I sometimes take a while to add prices for new models. Most of the work ran on subscriptions. I wouldn’t use the API estimate to set a budget.

## Try it on a bug you know well

Ask your coding agent to install [Shaka](https://github.com/shakacode/shaka), a free, MIT-licensed skill.

```text
Install Shaka from https://github.com/shakacode/shaka
Use the latest published stable release.
```

Then try a small task in a repo you know.

```text
/shaka Fix search when the query contains an apostrophe
Set up Shaka just for me if needed. Ask me before merging. Go
```

A couple of gaps in our own [1.0 release notes](https://github.com/shakacode/shaka/blob/v1.0.0/CHANGELOG.md) are worth pointing out. We tested Copilot installation but hadn’t verified a full delivery with it. We also skipped the behavioral release gate for 1.0. The [1.1 changelog](https://github.com/shakacode/shaka/blob/main/CHANGELOG.md) lists the integrated council command, takeover and polish separately.

When you open the PR, see if you can close the chat. Can you tell what changed, what ran against this commit and what you’d still have to try yourself?

That’s the test I wish I’d started with.
