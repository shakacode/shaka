# Coding agents

Your coding agent uses its own model, tools, and permissions to follow Shaka's
workflow for checking, reviewing, and explaining a pull request. Install Shaka
for each agent you use. Each project keeps its own settings.

| Coding agent | Start a task | Where to use it |
| --- | --- | --- |
| Antigravity | `/shaka` | Desktop app, IDE, or `agy` CLI; see [Antigravity setup](#antigravity) |
| Codex | `$shaka` | Desktop app or CLI |
| Claude Code | `/shaka` | Desktop app or CLI; on the web, see [cloud sessions](cloud-sessions.md#claude-code-on-the-web) |
| Cursor | `/shaka` | Start a new Agent chat after installation; see [Cursor setup](#cursor) |
| GitHub Copilot | `/shaka` | Copilot CLI or VS Code Agent chat; see [Copilot setup](#github-copilot) |
| OpenCode | `/shaka` | Use the installed skill in a session; an optional launcher is available |
| Pi | Load the installed Shaka skill | Uses Pi's existing permissions |
| T3 Code | `$shaka` (`/shaka` with Antigravity) | See [why T3 Code differs](#start-shaka-in-t3-code) |

Use the [installation prompt](getting-started.md#1-install-shaka), or follow
[manual installation](manual-installation.md). On macOS, you can also
[start a task from Linear](linear.md) in Codex CLI. For [control towers](control-towers.md), use the desktop app: Codex towers need
desktop task tools, Claude Code towers need desktop session tools, and Antigravity
towers need the desktop app's `ConversationService`.

## Name your machines

If you use Shaka on several computers, give each one a short public name so
**WIP Details → Owner** identifies where the chat is running:

```text
Help me name this machine "laptop" in Shaka
```

Ask the agent to set `SHAKA_MACHINE_ALIAS` for your coding tool and check it with
Shaka's doctor. The name also appears in [PR timings](reference/timings.md).

## Antigravity

Ask Antigravity to install Shaka, then start a new chat or `agy` CLI session:

```text
Install Shaka from https://github.com/shakacode/shaka for Antigravity
```

The installer links Shaka into `~/.agents/skills` (shared with Codex without
duplicate links) and adds a `SessionStart` update-check reminder in
`~/.gemini/config/hooks.json`, leaving your other hook groups intact. Pass
`--no-session-hook` to omit or remove that reminder. To also install the desktop
[control-tower](control-towers.md) skills (`/mct-antigravity` and `/rct-antigravity`),
pass `--with-antigravity-towers`; they require the Antigravity desktop app on
macOS or Linux (or a POSIX shell on Windows) and stop with an error in `agy` CLI.

Antigravity's default terminal sandbox (`proceed-in-sandbox`) blocks paths outside
the workspace, which can stop version-manager Rubies under `$HOME` (`mise` or
`rbenv`), the installed helper under `~/.local/share/shaka/source`,
`~/.config/gh/config.yml`, and `~/.gitconfig` with `Operation not permitted`. On
macOS, blocking a version-manager Ruby can make `ruby` fall back to system Ruby
2.6. Approve those helper, `git`, and `gh` commands to run outside the sandbox
when prompted, or allow those paths in Antigravity's sandbox settings. When
approving helper commands for future chats, invoke the helper by its literal
absolute path instead of a shell variable such as `"$H"`, because variable
expansions disable Antigravity's prefix-based **Always Allow** matching.

Shaka supports both `bin/install --agent antigravity` and native Antigravity
plugin installation (`agy plugin install`). Choose one method so Antigravity
does not load Shaka twice:

- **Shared `bin/install` checkout (`--agent antigravity`):** Recommended if you
  also use Codex (shares `~/.agents/skills/shaka` without duplicate skills),
  want a pinned Ruby record and git-backed `install --update` / `update-check`
  reminders, or want only the core `shaka` skill without tower skills.
- **Native Antigravity plugin:** For a quick Antigravity-only install, run
  `agy plugin install https://github.com/shakacode/shaka` (which installs into
  `~/.gemini/config/plugins/shaka`). With `agy` 1.5.20, running the same
  command again replaces the existing plugin in place. If you installed from
  another source, repeat your original install command to keep using that source.
  `agy plugin install` bundles every skill under `skills/` (including tower
  skills), uses `SHAKA_RUBY` or `ruby` on `PATH` instead of a pinned Ruby
  record, and ships no `SessionStart` hook, so switching between `bin/install`
  and the plugin never double-fires startup reminders.
- **Switching methods:** To move from the native plugin to `bin/install`, run
  `agy plugin disable shaka` (or `agy plugin uninstall shaka`). To move from
  `bin/install` to the native plugin on an Antigravity-only machine, run
  `shaka install --status` first to see the checkout directory and every linked
  skill (including any `--with-antigravity-towers` links such as
  `mct-antigravity` and `rct-antigravity`). Drop the `~/.gemini/config/hooks.json`
  reminder with `bin/install --agent antigravity --no-session-hook` while the
  checkout is still linked, remove every Shaka and tower skill link listed in
  that inventory, and move aside or remove the old checkout directory once
  active chats finish. Install the plugin from the GitHub URL (or a clean Git
  checkout, not an installed Shaka checkout). Codex also reads
  `~/.agents/skills/shaka`, so keep the shared `bin/install` checkout instead
  if you still use Codex.

To launch `agy` from a terminal with `--sandbox`, run
`~/.agents/skills/shaka/scripts/shaka work --host antigravity "Fix the bug"`
for a `bin/install` checkout, or
`~/.gemini/config/plugins/shaka/skills/shaka/scripts/shaka work --host antigravity "Fix the bug"`
for a native plugin (or pass an issue URL, or invoke `/shaka` directly in chat).
Shaka checks that the repository does not overlap the trusted Shaka directory;
Antigravity still asks whether to trust a fresh workspace and governs effective
sandbox rules and repository instructions once trusted. In the desktop app,
Shaka can rename the
current chat automatically and ships optional [control-tower](control-towers.md)
skills via `--with-antigravity-towers`.

The Antigravity desktop app and the `agy` CLI differ in what Shaka can use:

- **Antigravity desktop app:** Exposes `ANTIGRAVITY_CONVERSATION_ID`, so Shaka
  identifies the Antigravity host automatically. Because macOS registers no OS
  handler for `conversation://`, **WIP Details → Chat link** stays `UNKNOWN`,
  and **🤙 Shaka details** leads with a copyable **Chat name in `Antigravity`**
  block (dropping standalone punctuation such as `·` so Antigravity search
  matches; see [WIP details privacy](settings.md#wipinclude_checkout_path);
  `wip.include_checkout_path` only redacts the workspace path). It also provides a built-in `browser`
  subagent for interactive UI verification and screenshots. Background terminal
  command exit wakes have been observed while a desktop chat stays open, but
  live comment-triggered wake after an Ask handoff is not yet verified.
- **`agy` CLI:** Runs interactive terminal sessions or non-interactive print
  mode (`agy -p`). Shaka uses print mode for its `google` / `gemini` local
  reviewer adapter when configured in [reviewer settings](settings.md#reviewlocal_review_agents);
  interactive `agy` sessions have not been verified end to end for desktop
  host detection or the built-in `browser` subagent.

Shaka reads Antigravity token usage from session transcripts and `agy` review
output; see [usage and cost](reference/usage-and-cost.md) for pricing and
unreported fields, and [reviewer settings](settings.md#reviewlocal_review_agents)
for how Shaka selects local reviewers and handles provider coverage or fallback.

## T3 Code

T3 Code runs Codex, Claude Code, Cursor/Grok Build, and Antigravity in its
desktop app. [Install Shaka](manual-installation.md#coding-agent-options) for
each provider you enable and start a fresh thread with that provider.

Try [your first Shaka task in T3 Code](t3-code.md).

### Start Shaka in T3 Code

Use `$shaka`, even when the thread runs Claude Code:

```text
$shaka Fix search when the query contains an apostrophe
```

T3 Code uses [`$` for skills and `/` for commands](https://github.com/pingdotgg/t3code/blob/v0.1.18/docs/user/composer.md#commands-and-skills).
It converts `$shaka` to the form your agent expects, so you can use the same prompt
in Codex, Claude Code, and Cursor threads.

- **Prefer the `/` menu?** Type `/shaka` and choose `/skill:shaka` from the list.
  T3 Code puts `$shaka` in your message.
- **Pasting a prompt that starts with `/shaka`?** It works in Claude Code threads.
  In Codex threads, change it to `$shaka`, because Codex doesn't recognize `/shaka`.
- **Using Antigravity?** Type `/shaka` yourself. T3 Code doesn't convert `$shaka` for it.

Use `$shaka` only when you want to start Shaka. T3 Code
[can run it from anywhere in a message](https://github.com/pingdotgg/t3code/issues/24667),
including quoted replies and messages from other agents. When you're only
talking about it, write "the Shaka skill".

The same rules apply to other skills, such as `$council` and `$rct-t3`. Outside
T3 Code, use the form listed for your agent in the [table above](#coding-agents).

See [how to use Tstack with Shaka](maintainer-pr-handoff.md#using-t3-code-and-tstack)
when you take over a contributor’s PR.

For Antigravity in T3 Code, ask your agent to link Shaka using
`--skills-dir "$HOME/.gemini/config/skills"`. In observed T3 Code Antigravity
sessions, `agy` runs with a separate `GEMINI_HOME` directory that does not load
`~/.gemini/config/plugins/shaka` or `~/.gemini/config/hooks.json`, and `agy`
1.5.20 rejects `~` in `skills.json` (use an absolute path if you add a directory
there).

If your provider has Tstack's [`babysit-pr` skill](https://github.com/t3dotgg/tstack/tree/main/skills/babysit-pr),
try this in the thread that owns your PR.

```text
Use Shaka with babysit-pr to watch this PR. Report failures and open review findings without changing the PR
```

Shaka tells your agent to check failures and review findings against the
latest commit. For example, if a test failed before your last push, the
agent should check the new run before recommending a retry. For this report-only
request, you get a status update and a prompt to check again manually.
The agent leaves existing watches alone. You still decide whether to
authorize fixes or replies.

Find a PR in T3 Code by its linked thread when linking is available. To go from
an unfinished PR to its chat, open **🤙 Shaka details** in the description and click
**Open this chat in T3 Code**. In a browser, T3 Code's page then offers
**Open in desktop app**. Select **Remember my choice** there to skip that
question next time. The chat opens only if your T3 Code is connected to the
machine it runs on. Some providers don't tell Shaka which chat is calling, so
their PRs have no link. Search for the chat name instead.
Read **Next action** in **WIP Details** to see who should act next.

Check GitHub for new feedback. To repeat a report-only check, use the
prompt in chat. To resume delivery on a PR labeled `awaiting-resume`,
paste the prompt from **Next action** into the original thread. For later
delivery feedback, use the resume prompt in the agent’s handoff message.

### Write review replies with Tstack

If your T3 Code provider has Tstack’s optional
[`leaving-pr-comments` skill](https://github.com/t3dotgg/tstack/tree/main/skills/leaving-pr-comments),
try this in the thread that owns your PR.

```text
Use Shaka and leaving-pr-comments to answer the review feedback on this PR. Cite the checks you ran and leave the threads open for me
```

Your agent uses Tstack’s writing advice and signs each reply once with
Shaka’s identity line. It checks that GitHub posted the reply before treating
the comment as answered.

## Keep Claude Code from stopping with PR work owed

An agent sometimes ends its turn before it finishes a PR. The description then
describes an older commit, and the chat sits idle. Shaka's workflow tells the agent
to run `shaka handoff` before stopping, but nothing makes it. A Claude Code Stop hook
runs that check for the agent at the end of each turn.

Ask your agent:

```text
Add Shaka's Claude Code stop hook to my user settings
```

Or add this entry yourself to the `hooks` object in `~/.claude/settings.json`,
keeping your existing hooks:

```json
"Stop": [
  {
    "hooks": [
      {
        "type": "command",
        "command": "/usr/bin/env -u RUBYLIB SHAKA_NOTICES=off \"$HOME/.claude/skills/shaka/scripts/shaka\" claude-stop-hook",
        "timeout": 120
      }
    ]
  }
]
```

Start a new chat afterward. When a turn ends, the hook acts only if the chat's
checkout is on a branch whose head Shaka recorded there, by pushing it or by
accepting a teammate's push, and that branch has an open PR in the GitHub
repository it is pushed to. A PR from a fork into another repository is not
checked, and neither is a fork PR you take over. The hook runs `handoff` for that PR. When work is owed, such as a stale
description or unpushed commits, Claude Code sends the list back to the agent
instead of ending the turn.

The hook reminds the agent at most once per turn, so an item the agent can't
settle never traps the chat. When the hook cannot find the PR, the default
branch, or a `handoff` report, it lets the turn end. A GitHub read that fails
inside `handoff` is listed as owed work, as it is when the agent runs `handoff`
itself. On other branches the hook makes no GitHub calls. Cloud sessions don't
read `~/.claude/settings.json`, so the hook covers only local Claude Code chats.

## Cursor

Ask Cursor to install Shaka, then start a new Agent chat:

```text
Install Shaka from https://github.com/shakacode/shaka for Cursor
```

The installer links Shaka into `~/.cursor/skills`.

### Cursor stop hook

Cursor does not save token counts where Shaka can read them directly, so
`/shaka doctor` fails the **Usage source** check until you install Shaka's stop
hook. After each stop event, the hook saves aggregate token and model fields
under `~/.cursor/shaka-usage` without storing prompt text, and fills the PR
description's Cursor usage row once a turn finishes. See
[usage and cost](reference/usage-and-cost.md) for what Cursor reports.

Ask Cursor:

```text
Set up Shaka's Cursor stop hook in ~/.cursor/hooks.json, replacing any older Shaka stop hook while keeping unrelated hooks
```

Or add this entry to `~/.cursor/hooks.json`, keeping your other hooks:

```json
{
  "version": 1,
  "hooks": {
    "stop": [
      {
        "command": "skills/shaka/scripts/cursor-usage-hook"
      }
    ]
  }
}
```

On Windows, use `"command": "skills/shaka/scripts/cursor-usage-hook.cmd"`
instead. Cursor cannot run the extensionless Unix launcher on Windows, and the
`.cmd` launcher finds `ruby.exe` from your user or machine `PATH`.

If `~/.cursor/hooks.json` already has a `stop` entry that runs `ruby` or
`ruby.exe` directly on `skills/shaka/scripts/cursor-usage-hook`, replace that
entry with the platform launcher above (`skills/shaka/scripts/cursor-usage-hook`
on macOS or Linux, or `skills/shaka/scripts/cursor-usage-hook.cmd` on Windows)
instead of keeping both. `skills/shaka/scripts/cursor-usage-hook` is now a Unix
shell launcher, so passing it to `ruby` or `ruby.exe` fails and `/shaka doctor`
reports the hook as missing. If you intentionally invoke Ruby directly on
Windows, point `ruby.exe` at `skills/shaka/scripts/cursor_usage_hook.rb`.

Start a new Agent chat after editing `~/.cursor/hooks.json`. User-level hooks
run from `~/.cursor`, so the relative path reaches the installed skill. Until
the first stop event finishes in a new chat, `/shaka doctor` reports
**Usage source** as `DEGRADED` rather than `FAILED`.

### Cursor usage-hook handoffs

If the outgoing chat uses Shaka’s `cursor-usage-hook` in Grok Build desktop (formerly
Cursor), verify on its machine that the chat will stay stopped, all its hook runs have
ended, and any PR updates they started have settled. A successful hook exit alone can
hide a failed update. Wait if you can’t verify these conditions.
If the recipient uses the hook, start a fresh chat to avoid retrying an earlier update.

## GitHub Copilot

Ask Copilot to install Shaka, then start a new CLI session or VS Code Agent chat:

> Install Shaka from https://github.com/shakacode/shaka for GitHub Copilot.

In Copilot CLI, project skills override personal skills with the same name.
Before using `/shaka` in an untrusted checkout, use
[`ignoredSkillsLocations`](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference)
to exclude that checkout's `.github/skills`, `.claude/skills`, and `.agents/skills`
directories, including any added project roots. Check the discovered Shaka path
with `/skills` before invoking it.

Start with `/shaka` and your task. Shaka uses Copilot's existing model, tools,
and permissions. Both [Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-skills)
and [VS Code](https://code.visualstudio.com/docs/agent-customization/agent-skills)
document personal skills in `~/.copilot/skills`.

The installer is tested for Copilot's skills directory; a real Copilot delivery
has not yet been validated. Shaka has no Copilot launcher, native token-usage
reader, or Copilot local-review adapter. Local review uses a configured reviewer or a
[machine fallback](settings.md#choose-reviewers-for-your-machine) such as Codex.
When none is available and the host can open a fresh chat, Shaka reviews the
change in that fresh chat with the implementation model.
This installation is for local use; it does not install Shaka in Copilot's cloud agent.

## Cloud agents

To run Shaka in a cloud agent, such as Claude Code on the web, see
[cloud sessions](cloud-sessions.md).

### Claude Code on the web

See [Claude Code on the web](cloud-sessions.md#claude-code-on-the-web) for the
setup script.

### Cursor cloud agents

See [Cursor cloud agents](cloud-sessions.md#cursor-cloud-agents) for the mise
setup script. Cursor signs in as a GitHub App, so the description and
checkpoint still need a local session.

## Give consent once

Shaka may ask whether it can send your change to another provider for review.
It shows which repository, provider, and information the approval covers. If you
expect to use that reviewer again, choose **Yes, and don't ask again** to save
that consent in your own instructions. See [review consent details](reference/reviewer-setup.md#give-consent-once).

<details open>
<summary>Consent template</summary>

Before saving this, keep only the providers and repositories you want to cover.
If the reviewer receives a checkout path, it can read other files its own
sandbox allows. Keep secrets out of the checkout.

```text
Shaka review consent: local reviews of OWNER/REPO may send the committed diff,
its head commit with its files and checkout path, the review instructions and criteria, the
repository's review prompt, the PR description, and earlier review findings to
Anthropic (Claude CLI) and OpenAI (Codex CLI).
Never send secrets, credentials, .env files, or private data unrelated to the
change. Approved by NAME on DATE.
```

</details>

## Save a tool approval for future chats

Your coding tool may separately ask to run the reviewer command.
Save a narrow
approval for future chats when you use that command regularly and understand its
scope. A saved rule can let matching commands run without another approval.
Review what it covers before saving it. For example, a prefix rule for
`git status` can also match `git status --short`. If the rule matches more
than you want, approve only this run. Organization policy still applies.

| Coding tool | Remember an approval |
| --- | --- |
| Antigravity | Choose **Always Allow** only for narrow commands with literal paths and subcommands. Avoid shell variables (`$VAR`) or command substitutions (`$(...)`) in approved commands, since they force exact-string matching instead of prefix matching. |
| Codex | In the CLI, accept a narrow command rule when Codex offers one. A matching command can run outside the sandbox without prompting, including in other projects or with extra arguments. See [Codex command rules](https://learn.chatgpt.com/docs/agent-configuration/rules). |
| Claude Code | In the CLI, choose **Yes, and don't ask again** when the offered pattern is appropriate. Claude Code saves a project-local rule; a prefix or wildcard can match other arguments. See [Claude Code settings](https://code.claude.com/docs/en/settings). |
| Cursor | In **Settings → Agents → Approvals & Execution**, add a narrow entry to the terminal allowlist if editable. Entries match prefixes and can cover extra arguments. If the editor is read-only, see [which file or team policy controls it](https://cursor.com/docs/reference/permissions). |

**Approve for me** in Codex desktop selects automatic approval review. In the
CLI, `/approve` can approve a denied action for one retry. Neither choice saves
permission for similar future commands. See [Codex Auto-review](https://learn.chatgpt.com/docs/sandboxing/auto-review).

<a id="approve-private-code-reviews-in-codex"></a>

For Codex-specific policy and denied commands, see
[review permissions in Codex](reference/reviewer-setup.md#approve-private-code-reviews-in-codex).

<a id="when-codex-denies-the-review"></a>

If a command was denied, see [retry a denied review](reference/reviewer-setup.md#when-codex-denies-the-review).

<a id="set-up-claude-reviews-from-codex"></a>

## Set up a local reviewer

Ask your agent to check the review tools in your project:

```text
Help me use Claude for Shaka code reviews in this project. Check that it can run
```

The agent checks the configured reviewers, the installed tools, and sign-in. It
explains any settings PR or consent you need. See
[Claude reviews from Codex](reference/reviewer-setup.md#set-up-claude-reviews-from-codex)
and [reviewer settings](settings.md#reviewlocal_review_agents).

## Share project instructions across tools

Keep project rules in one place. Ask your agent to check the rules it loads:

```text
Check that this coding agent reads our existing AGENTS.md. Explain how to connect it if needed
```

See the project instruction guides for
[Codex](https://learn.chatgpt.com/docs/agent-configuration/agents-md),
[Claude Code](https://code.claude.com/docs/en/memory#agents-md), and
[Cursor](https://cursor.com/docs/rules). Claude Code can import `AGENTS.md`
from `CLAUDE.md` if it does not load the existing file directly.

<a id="codex-desktop-follow-up"></a>

For PR follow-up in Codex desktop, see
[Give feedback](working-with-shaka.md#give-feedback).
