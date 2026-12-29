# Shaka in T3 Code

Start a task in [T3 Code](https://github.com/pingdotgg/t3code) on your computer.
To open the same thread on your phone, [connect your phone to T3 Code](https://github.com/pingdotgg/t3code/blob/v0.1.18/docs/user/remote-access.md)
and keep the host computer awake with T3 Code running. From either device,
you can ask for another test or approve a ready pull request (PR) for merge.

## Set up your agent

[Install Shaka](getting-started.md#1-install-shaka) for the agent you use in
T3 Code. Open a fresh thread with that agent in your project. Run
`$shaka doctor` in Codex or `/shaka doctor` in Claude Code.
For other agents, see [T3 Code setup](coding-agents.md#t3-code).

Resolve any problems the agent reports. If only the project settings are
missing, the example below asks for a [local setup](getting-started.md#2-set-up-your-project).

## Try one change

Pick a bug you can reproduce. Replace the example bug with yours.
In Claude Code, start with `/shaka` instead of `$shaka`.

```text
$shaka Fix search for O'Brien
If there are no shared settings,
set up Shaka just for me.
Ask me before merging. Go
```

Want a second opinion from several AI providers? Add `with council` to
the first line **before you send it**. For eligible tasks, reviewers from
at least two companies check the same commit with your consent. Their reports
count as Shaka's local review. The separate `/council` skill gives advice only.

For fork PRs or projects with `review.local_excluded_paths`, the agent offers
your configured reviewers instead. Check [council restrictions and reviewer access](t3-review-council.md#what-you-give-up)
before you decide.

## Decide from the thread

Open the GitHub PR linked from the thread. In [Verification](pr-verification.md),
check which tests ran and what the agent couldn't verify. For the search fix,
look for a test that finds the right customer and excludes unrelated results.
If the test only checks that search didn't crash, reply in the same thread.

```text
Show me a test that finds O'Brien
and excludes a different customer
```

Check the updated PR. With [Ask](working-with-shaka.md#choose-a-merge-policy),
you decide when to merge. Once the PR is ready, merge it on GitHub or tell
the agent it can merge. Required checks and approvals still apply.

Check GitHub for later feedback. If you see `awaiting-resume`, copy
**Next action** from **WIP Details** on the PR into the original T3 Code thread.
