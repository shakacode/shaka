# Shaka in T3 Code

Start a task in [T3 Code](https://github.com/pingdotgg/t3code) on your computer.
When you're away from your desk, open the same thread on your phone. You can
ask for another test or give the agent permission to merge a ready pull request (PR).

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
the first line **before you send it**. With your consent, reviewers from
at least two companies check the same commit. Their reports count as
Shaka's local review. Read [what reviewers can access](t3-review-council.md#what-you-give-up)
before you decide. The separate `/council` skill gives advice only.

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
