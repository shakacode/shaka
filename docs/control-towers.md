# Control towers

![A central coordination tower connects three smaller towers, each with its own platform and work units.](img/coordinated-towers.webp)

Use control-tower chats to choose work and follow progress across your coding tasks.
Try [a few Shaka tasks](getting-started.md) first.

A **Repository Control Tower (RCT)** gives you one chat for choosing work and
following PRs in a repository.
A **Master Control Tower (MCT)** coordinates work across RCTs. It also tracks
dependencies, such as a library fix an application upgrade needs.

![A Master Control Tower coordinates Repository Control Towers. Each repository tower follows its delivery tasks, and each task has one owner.](img/control-towers.svg)

## Set up your towers

For Codex, ask your agent:

```text
Install Shaka's control towers for Codex
```

1. Open your existing master chat or choose one to coordinate your projects.
   After a Shaka update, first
   [stop any scheduled installer](keep-shaka-up-to-date.md#stop-a-scheduled-check)
   and ask your agent to check status and verify the installation. Run `$mct` before setting up a
   repository tower.
2. In each repository's checkout or worktree, run `$rct` to connect its chat
   to the master.

You can keep your current chat if the repository is saved as a Codex project on
that computer. Setup needs exactly one matching project and a verified master.
When the master identifies an existing repository tower, setup links to its chat.
A new tower gets its title and pin after the master acknowledges its registration.
If the owner chat becomes unavailable, ask the maintainer to restore access.
Setup preserves the existing registration.

In Claude Code, use `/mct-claude` and `/rct-claude` instead. In Antigravity, ask
your agent to install Shaka's control towers for Antigravity, then use
`/mct-antigravity` in your master chat and `/rct-antigravity` in each repository
chat. Use the desktop apps for tower setup; see [coding agents](coding-agents.md)
for other environments.

In Claude Code, a message from a new tower may not start the master's chat; in
Antigravity, towers record their setup locally without posting into sibling chats.
In either app, send `/mct-claude` or `/mct-antigravity` in the master again after
setting up a repository tower so the master verifies it. The repository tower is
usable before that.

Once setup reports completion, ask the tower what needs attention. In Codex,
that requires the acknowledgment, title, and pin. You choose which task starts.
Setup starts no backlog work or recurring scans.

Keep each tower set in one environment: Codex, Claude Code, and Antigravity cannot
read each other's sessions. Ask the owning tower to explain its setup, ownership, or
handoff before moving work between environments.

### Switch Codex tower versions

Ask your agent to inspect and install an exact revision.

```text
Follow https://github.com/shakacode/shaka/blob/main/skills/shaka/references/codex-tower-installation.md#switch-codex-tower-versions
Install an inspected revision and verify the same tower owners before and after switching
```

Before changing versions, the agent
[stops any scheduled installer](keep-shaka-up-to-date.md#stop-a-scheduled-check),
verifies the active installation, and checks the incoming registration rules.
If they may differ, the agent asks you to pause new setups while existing
reservations finish with their recorded owners. The agent verifies the owners
with the master and keeps the current version in place if any owner cannot be
verified. After the switch, the agent reloads `$mct` in the existing master
and confirms the same owners before setup resumes. To keep daily notices, either
[replace a stopped installer with a check](keep-shaka-up-to-date.md#schedule-a-daily-update-or-check)
or [point an existing check at the active helper](keep-shaka-up-to-date.md#move-an-installation-with-a-scheduled-check).

<a id="run-a-bounded-batch"></a>

## Choose what to work on

In your repository's RCT chat, ask:

```text
What should we tackle next?
```

The RCT recommends one task and explains why it matters. When it looks right:

```text
Start that task with Shaka and Ask
```

To work on several tasks at once, ask:

```text
Suggest a batch of up to three
```

Expect a short proposal showing which tasks can proceed together and which need
to wait. You can narrow it with a request such as “Focus on checkout reliability.”

When the selection looks right:

```text
Start that batch with Shaka and Ask. Coordinate the chats
```

**Ask** brings each PR back to you for a merge decision. The RCT reuses existing
chats and creates any missing ones. Each task stays with one chat through testing,
review, and its PR. In Codex and Claude Code, ask the RCT to resume a stopped chat.

In Claude Code, the tower offers each task as a session you start with a click, so
you can watch, steer, and archive it. Ask for unattended work, such as “Don't wait
for me to click,” and it starts background agents instead. Those agents don't
appear in your session list and stop when the tower chat ends. Each one opens its
own PR and stops for your merge decision, even under `auto`.

In Antigravity, when the checkout's `origin` remote and GitHub CLI default match
the verified repository, the tower launches each approved delivery as its own
tracked conversation and returns a clickable `conversation://` link alongside the
PR link (otherwise it gives you the prepared `/shaka` prompt to start in a new
chat). Each launched delivery works on its PR (opening a new PR or adopting an
explicitly transferred one) and stops for your merge decision, even under `auto`.
Because Antigravity towers do not post into existing sibling chats, open a delivery
chat via its `conversation://` link when it stops or needs your answer.

See [merge policies](working-with-shaka.md#choose-a-merge-policy) for Ask and `auto`.
Setting up towers or starting a batch does not authorize a deployment.

## Follow the work

```text
How is the work going? Show what needs my attention, with PR and chat links
```

A useful update combines the latest chat reports with the current PRs on
GitHub. It should tell you what changed and what happens next:

| Status | What to expect |
| --- | --- |
| In progress | What the chat is working on and what comes next, such as implementing the fix, then running tests |
| Ready for review | A PR with completed checks, review results, and evidence that the change works |
| Blocked | The specific problem, the chat handling it, and its next action; if it needs your input, the question and recommendation |
| Replaced by other work | A link to the replacement and a recommendation for the old issue or PR |
| Merged | The merged PR and any other work it unblocks |

A chat can handle some blockers, such as waiting for CI, without your input.
The update should distinguish those from decisions that need your attention.

Before merging, check [how the PR’s latest changes were verified and what remains
unverified](reference/pr-record.md#verification-results).

## Unblock dependent work

When a prerequisite PR merges, tell the RCT:

```text
PR #123 merged. Have the waiting chats update their PRs and recheck them
```

Those chats need to incorporate the merged fix, rerun their checks, and refresh
affected reviews and manual checks. Wait for their updated results before treating
the dependent PRs as ready.
Any outstanding security or business decision still needs to be settled.

### If your project shares one test environment

Some projects have a database or test server that only one chat can use at a
time. You can ask:

```text
Let the checkout fix use the shared test environment next
```

Let the current test run finish. The next chat must reserve the environment
using the project’s existing process before testing. Other chats can continue
work that doesn’t need it. Shaka does not include an environment scheduler.

## Decide what to merge first

```text
Which PRs should I merge first? Include PR and chat links
```

Expect ready PRs in recommended order, with a brief reason for each. List blocked
PRs separately, with the next action and the chat handling it.

The recommendation should weigh impact and readiness together. A tested fix for
lost orders may deserve attention before a development convenience. An urgent
PR that still needs a security review should name that blocker and the next step.

Here is an example response from an RCT in Codex:

![RCT response ranking PRs for merge attention, with links to each PR and its chat and a separate list of blocked PRs.](https://github.com/user-attachments/assets/6da53ac1-efad-4146-b334-ac8546a49144)

*Example snapshot: merge priorities first, remaining blockers below.*

Open a PR to review it, or its chat to ask questions. Merge one PR at a time.
After each merge, have the next chat recheck its PR against the updated base.
Under Ask, you decide whether each PR should merge.

Codex chat links open in your app; they are not public conversation shares.
