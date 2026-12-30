# Control towers

![A central coordination tower connects three smaller towers, each with its own platform and work units.](img/coordinated-towers.webp)

Use control-tower chats to choose work and follow progress across your coding tasks.
Try [a few Shaka tasks](getting-started.md) first.

A **Repository Control Tower (RCT)** gives you one chat for choosing work and
following PRs in a repository. **You can set up an RCT without a master.**
An optional **Master Control Tower (MCT)** coordinates work across RCTs. It also tracks
dependencies, such as a library fix an application upgrade needs.

![A Master Control Tower coordinates Repository Control Towers. Each repository tower follows its delivery tasks, and each task has one owner.](img/control-towers.svg)

## Set up your towers

If you use the [native Antigravity plugin](coding-agents.md#antigravity), you
already have the tower skills. Skip installation and use the commands below.
For checkout installs, ask your agent to add the skills for your app. For example:

```text
Install Shaka with --agent codex --with-rct
```

In Claude Code desktop, keep the `MCT — Shaka` and `RCT — Shaka` title suffixes
while towers are active. Restore them on older renamed towers before setup.
Removing a suffix takes that chat out of discovery.

Open a chat in the repository checkout or worktree and run the repository
command. After setup, ask the RCT to recommend work. On Codex desktop with
an existing master, wait for its acknowledgment first. Installing a pair of
skills doesn't create a master chat.

| App | Repository chat | Optional separate master chat |
| --- | --- | --- |
| Codex desktop | `$rct` | `$mct` |
| Claude Code desktop | `/rct-claude` | `/mct-claude` |
| Antigravity desktop | `/rct-antigravity` | `/mct-antigravity` |
| T3 Code with Codex | `$rct-t3` | `$mct-t3` |
| T3 Code with Claude Code or Antigravity | `/rct-t3` | `/mct-t3` |

Codex desktop needs exactly one matching saved project on this computer.
For Claude Code desktop, ask for `--agent claude --with-claude-towers`.
For Antigravity checkout installs, ask for `--agent antigravity --with-antigravity-towers`.
For a custom install, use the existing `--skills-dir` instead of `--agent`.
See [coding agents](coding-agents.md) for other environments.

In T3 Code, ask your agent to install the tower skills into the skills directory
for each provider you use (see [T3 Code setup](coding-agents.md#t3-code) for
provider directories such as `$HOME/.gemini/config/skills` for T3 Antigravity).

```text
Install Shaka's T3 Code control towers with --with-t3-towers in each provider's skills directory
```

Each T3 repository needs [team settings](settings-guide.md#use-individual-or-team-settings)
committed on its default branch. Repository towers work independently, even
when a master exists. For work across repositories, your tower checks issues
and PRs first. If the order is unclear, it reads the other tower’s decision
without sending a message. You decide if that tower is missing or the evidence
conflicts or leaves the order unclear.

If you ask for a master, it can coordinate threads across providers
in the same T3 Code environment that expose `T3CODE_THREAD_ID` and T3's native thread
tools. In live runs, a Codex master has verified a repository tower set up in Claude
Code. Tower setup in Antigravity and Cursor threads is unverified.

## Add a master when repositories depend on each other

Keep your repository chats. Run the master command in a separate chat in the
same app, or reuse your existing master.

- **Codex desktop** — Ask your agent to add `--agent codex --with-mct` if needed
  (for a custom install, select its existing Codex `--skills-dir` instead of `--agent codex`). Run `$rct` again in each
  existing repository chat and wait for the master to acknowledge registration.
  If the master replies without acknowledging it, run `$rct` again in the same
  repository chat.
  Until you start pairing, standalone chats can continue local work.
- **Claude Code and Antigravity** — The master verifies existing
  towers from their setup records. For later additions, rerun the master
  command after the repository chat finishes setup.
- **T3 Code** — Repository towers skip master registration. To check new
  towers, rerun `/mct-t3` (or `$mct-t3` in Codex) in the master after their
  setup finishes. Ask for the master when you want it to coordinate a decision.

If you retire the master, the repository chats keep working. In Codex, run `$rct`
again in any chat still waiting for its acknowledgment. If setup reports
conflicting towers or an unreadable record, resolve that before retrying.

In any environment, once setup is complete, ask your repository tower what needs
attention. You choose which task starts. Setup starts no backlog work or
recurring scans.

Keep each tower set in one environment. Standalone Codex, Claude Code, and
Antigravity apps each see their own sessions. Ask the owning tower to explain
its setup, ownership, or handoff before moving work between environments.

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

**Ask** brings each PR back to you for a merge decision. In Codex, Claude Code,
and Antigravity, the RCT reuses existing chats and creates any missing ones for a
batch. Each task stays with one chat through testing, review, and its PR. In
Codex and Claude Code, ask the RCT to resume a stopped chat.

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

In T3 Code, `/rct-t3` (or `$rct-t3` in Codex) reconciles open PRs and active threads
across every provider, then gives you a ready-to-paste Shaka prompt (`$shaka` in
Codex, `/shaka` in Claude Code and Antigravity) to open in a fresh T3 Code worktree
thread rather than launching threads automatically.

```text
Prepare a Shaka prompt for that task with Ask
```

See [merge policies](working-with-shaka.md#choose-a-merge-policy) for Ask and `auto`.
Setting up towers or starting a batch does not authorize a deployment.

## Take over a stopped PR

Tell the RCT that the previous chat has stopped:

```text
The chat working on PR #123 has stopped. Take over the PR
```

The RCT offers a fresh chat, or gives you a prompt to start one. That chat becomes the
PR's owner, and the RCT follows its progress. Keep the previous chat stopped so two
chats don't change the same branch.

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
