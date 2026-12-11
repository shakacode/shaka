# Official installation

Use this procedure when handling an official Shaka installation, update, or
verification request. For people who want to run the commands themselves, share
[Install Shaka manually](https://github.com/shakacode/shaka/blob/main/docs/manual-installation.md).
Require Ruby 3.4 or later, Git, and authenticated GitHub CLI; see
[prerequisite details](installation.md#prerequisites). Checkout installs (`bin/install`) record their own Ruby
and ignore project Ruby and Bundler settings; native Antigravity plugins use `SHAKA_RUBY` or `ruby` on `PATH`
(see [Antigravity setup](https://github.com/shakacode/shaka/blob/main/docs/coding-agents.md#antigravity)).
Never edit the dedicated checkout.

## Install

Route the request before cloning:

- **Named release version:** follow
  [Install a published release](#install-a-published-release) for that version.
- **Named branch or unconditional source install** (where source is not merely a
  fallback if no release exists): follow the source clone below.
- **Otherwise** (including prompts that allow source only as a fallback): check official
  GitHub releases for the latest published version at or above 1.0.0 by semantic version,
  excluding drafts and prereleases. If one exists, follow
  [Install a published release](#install-a-published-release). If the lookup succeeds with
  no suitable release, install from source only when the user already allowed that
  fallback; otherwise ask and wait without cloning. If the lookup fails, report it as
  unverified and ask before falling back to source.

Only after a named-branch request, an unconditional source request, or an allowed
source fallback: review the source and installer, then clone outside project
repositories:

```bash
umask 022
mkdir -p "$HOME/.local/share/shaka"
git clone https://github.com/shakacode/shaka.git "$HOME/.local/share/shaka/source"
"$HOME/.local/share/shaka/source/bin/install" --agent codex
```

For a named branch `NAME`, pass `--branch NAME` to both `git clone` and `bin/install`
(plus `--directory DIR` when not using the default path).

On Windows, add `--config core.autocrlf=false --config core.eol=lf` to the `git clone`, or the
installer refuses the checkout because Git converted its line endings. From PowerShell or cmd,
start the installer as `ruby PATH\bin\install`, since Windows cannot run the extensionless script.

Default: `~/.local/share/shaka/source`; respect chosen locations with `--directory DIR`.
The installer refuses `~/.agents/` and every directory under it, where settings live, and
refuses `~/.gemini/config/plugins/`, where Antigravity keeps native plugins.
To recover a Codex tower installation there, use
[installation recovery](codex-tower-installation.md#recover-a-codex-tower-installation). For other
installations, follow [Before take-over](#before-take-over) and use the
command the refusal names, or show its decision to the user.
Keep the old checkout until the new installation verifies and let the user
decide what to do with it and any contents at the default location.
Use the registered helper to preserve an existing installation’s chosen path; the default applies to new installations.
Keep it for direct links and develop separately. `~/agent-tools/shaka` is an optional example.
Every action refuses a checkout that is itself a linked worktree. Show the user the step that refusal ends with,
and run neither that step nor the registered helper's status for it.
For Codex towers, use the linked-worktree guidance under
[installation recovery](codex-tower-installation.md#recover-a-codex-tower-installation).
Installation refuses a checkout with linked worktrees or extra local branches; verify and update warn.
To move Codex tower links off a development clone, use
[switching tower versions](codex-tower-installation.md#switch-codex-tower-versions)
for an inspected destination. For other installs, follow
[Before take-over](#before-take-over) and use the take-over its message names.
Show the user any steps that remove worktrees or branches and leave those
steps to them.
This directory is the Shaka source, not configuration; each project keeps its settings in its own `.agents/shaka/`.

<a id="use-shaka-in-claude-code"></a>
<a id="use-shaka-in-cursor"></a>
<a id="use-shaka-in-opencode"></a>

| `--agent` | Skill links | Invocation |
| --- | --- | --- |
| `codex` (default) | `~/.agents/skills` | `$shaka` |
| `antigravity` | `~/.agents/skills` | `/shaka` in Antigravity or `agy` CLI |
| `claude` | `~/.claude/skills` | `/shaka` |
| `cursor` | `~/.cursor/skills` | `/shaka` in a new Agent chat |
| `opencode` | `~/.config/opencode/skills` | `/shaka` in a new session |
| `copilot` | `~/.copilot/skills` | `/shaka` in Copilot CLI or VS Code Agent chat |

Repeat `--agent` for several hosts, or use `--directory SOURCE --skills-dir DIR` for a custom directory.
For a native Antigravity plugin install instead of `bin/install`, use `agy plugin install https://github.com/shakacode/shaka`
(see [Antigravity setup](https://github.com/shakacode/shaka/blob/main/docs/coding-agents.md#antigravity));
keep `bin/install` when Codex and Antigravity share `~/.agents/skills`.
Add `--with-mct` for the Codex master, `--with-rct` for its repository tower,
`--with-claude-towers` for Claude towers, or `--with-antigravity-towers` for
Antigravity towers. Codex flags are independent; both
may be selected. Default installation includes only Shaka.
Before adding Codex tower skills to an existing installation,
[stop any scheduled install](codex-tower-installation.md#stop-a-scheduled-install-before-using-codex-towers).
Read status and follow [tower recovery](codex-tower-installation.md#recover-a-codex-tower-installation) if needed.
If the installer lacks a Codex tower flag, install an inspected revision
through [switching tower versions](codex-tower-installation.md#switch-codex-tower-versions)
before selecting the tower. If no Codex tower exists yet, use the first-time
setup path in the [ownership checks](codex-tower-installation.md#preserve-owners-when-tower-rules-may-change).
If the maintainer wants a daily check after setup,
follow [daily check setup](codex-tower-installation.md#use-a-daily-check-for-codex-towers).
For other tower flags, update Shaka first.
Use installer-owned or root-owned protected files and directories, without group
or world write access. Reinstallation preserves recognized towers and registered hosts.
Ask the user to start a new chat and look for **Shaka**. If the list is stale,
ask them to restart the host. Tower flags apply
to every selected host; install hosts separately when their roles differ.
For an existing permission error, remove group/world write access from the named
paths you own, or select a protected location. Preserve file contents and executable bits.

## Before take-over

For a Codex tower version switch, follow
[switching tower versions](codex-tower-installation.md#switch-codex-tower-versions)
before moving any links and before resuming setup afterward.

### Check links and hooks

Before any take-over, record the active checkout, origin, branch or release,
commit, each record's host directories and selected skills, live link targets,
and any Shaka Claude Code or Antigravity `SessionStart` hook. Take-over moves every registered link of the checkout
it replaces. If a hook follows one of those links, it runs the
incoming source when a chat starts. Explain which links and hooks are affected.
If the request covers only one host and another host's link would move, get
the user's approval for the wider change before running take-over.

## Verify and update

### Install a published release

When switching an existing Codex tower installation, use
[switching tower versions](codex-tower-installation.md#switch-codex-tower-versions)
to authorize and carry out the move.

#### Prepare a published release

Verify that `vVERSION` is a published GitHub release, never a draft or
unpublished tag (exclude prereleases unless the user explicitly requested a
published prerelease).

Prepare a dedicated detached tag checkout `DIR` with no local branches:

```bash
(
  set -euo pipefail
  umask 022
  test ! -e DIR
  git clone --no-checkout -- https://github.com/shakacode/shaka.git DIR
  git -C DIR fetch --quiet origin tag "vVERSION"
  git -C DIR checkout --detach "refs/tags/vVERSION"
  git -C DIR for-each-ref --format='%(refname:lstrip=2)' refs/heads/ | while read -r name; do
    git -C DIR branch -D "$name"
  done
)
```

Do not use `git clone --branch vVERSION`: when a branch shares the tag's name,
clone creates a local branch that makes installation refuse the checkout. On
Windows, run the block in Git Bash with the line-ending flags from
[Install](#install), and run `bin/install` as
`RUBY --disable-gems --disable-rubyopt …\bin\install` using Ruby 3.4 or later.
Confirm `git -C DIR branch --show-current` and
`git -C DIR for-each-ref --format='%(refname)' refs/heads/` are empty, then
inspect the checked-out files before running any script in `DIR`.

#### Install or switch to the prepared release

- **First installation:** run
  `DIR/bin/install --release VERSION --directory DIR --agent HOST` (or pass
  `--skills-dir SKILLS_DIR` for a custom skills directory).
- **Switching a Codex tower installation:** use
  [switching tower versions](codex-tower-installation.md#switch-codex-tower-versions).
- **Switching an installation without Codex towers:**
  1. Follow [Before take-over](#before-take-over) and prepare a fresh `DIR` above.
  2. For any affected Shaka project (from the workspace, or ask when outside a
     project), confirm `DIR`'s helper passes
     [Project settings check criteria](migration.md#project-settings-check-criteria).
  3. [Choose the release installer](#choose-an-installer-for-a-release-switch) and
     run `bin/install --take-over --directory DIR --release VERSION`.
  4. Re-run step 2's check with the newly active installation before resuming
     held work.

The installer selects `refs/tags/vVERSION`, checks the declared version, and records
its commit in a detached checkout. `--branch` and `--release` are mutually exclusive.
Tags missing the release-installation module are refused before host links change.
Source installations without either flag retain the pilot's `main` default.
New gem installations select their own version. To reuse an existing custom installation,
run its registered helper or pass `--directory DIR`; installation there keeps its source
selection. An explicit repository or branch overrides the gem default.

#### Choose an installer for a release switch

For Codex towers, [choose a tower installer](codex-tower-installation.md#choose-a-tower-installer).
For other installations, use the following release selection.

Prefer the registered installer when its `--help` lists `--release`.
Otherwise run `DIR/bin/install`. Pass `--skills-dir SKILLS_DIR` with the
intended owner's recorded skills directory when replacing a custom-only
installation or when more than one registered checkout exists. Pass
`--repository URL` when changing origins.

#### Maintain or restore a release

To roll back, [restore the saved installation](installation.md#restore-the-saved-installation).
Keep both checkouts so active chats can use the previous helper. Release `install --update` checks
that the remote tag still resolves to the recorded commit; it never advances to `main`
or another release. A missing or moved tag fails. `update-check` reports the local pin,
without checking for newer releases.

### Run the helper in PowerShell

Use absolute paths to the trusted helper and the Ruby that installed Shaka.
Read `.git/shaka-ruby` in an official checkout or `.shaka-ruby` in a managed
package's parent directory. If you use `SHAKA_RUBY`, use that Ruby's absolute path.

In PowerShell, replace both example paths and double any single quote inside a path.

```powershell
& 'C:\path\to\ruby.exe' --disable-gems --disable-rubyopt 'C:\path\to\shaka\skills\shaka\scripts\shaka.rb' workflow
```

When a procedure calls `scripts/shaka`, keep its subcommand and arguments.
If the recorded Ruby is unavailable, use a trusted Ruby 3.4 or later to read
`ruby DIR/bin/install --status`. For a Codex tower installation, use
[tower recovery](codex-tower-installation.md#recover-a-codex-tower-installation)
before writing any installation records. Other installations can follow the
repair step in status with approval.

### Maintain a branch installation

The installer prints an update reminder for every host and custom skills directory.

`update-check` compares the checkout's HEAD commit with its registered origin branch from any folder.
`drift` means the checkout moved. An `unknown` result names its reason.
For 23 hours after a GitHub comparison, `update-check` repeats that answer with its
`checked_at` time while HEAD, the recorded revision, the compared branch, and
the presence of Codex tower skills stay the same.
`bin/install --agent claude` and `--agent antigravity` add a `SessionStart` hook that reports the saved `update-check`
answer when each chat starts (`~/.claude/settings.json` or `~/.gemini/config/hooks.json`); `--no-session-hook` removes
it, and `install --update` leaves it unchanged.
For a daily schedule, follow [keep Shaka up to date](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md).
For Codex towers, use the [tower installation procedure](codex-tower-installation.md)
for scheduling, version changes, and repair. The commands that change an
installation below apply to other installations.
Use the registered helper at its literal absolute path. On native Windows,
use the [PowerShell invocation above](#run-the-helper-in-powershell). See
[Antigravity setup](https://github.com/shakacode/shaka/blob/main/docs/coding-agents.md#antigravity) for Antigravity
approval matching.

Ask the user to finish active Shaka chats before updating the linked checkout.

```bash
/path/to/shaka/skills/shaka/scripts/shaka install --verify
/path/to/shaka/skills/shaka/scripts/shaka update-check
/path/to/shaka/skills/shaka/scripts/shaka install --update
```

Verification checks checkout identity, cleanliness, links, and Ruby without changes.
When verification or update refuses, except for a linked-worktree refusal (show its step instead),
or the user asks which install is in use, run the registered helper's `install --status`
(`--json` for tools) and relay its state and location. When the helper stops because
its recorded Ruby is unavailable, run `ruby DIR/bin/install --status` with Ruby 3.4 or later instead.
Status is read-only and offline. For a healthy Codex tower installation, use
`update-check` for update advice and the
[tower version switch](codex-tower-installation.md#switch-codex-tower-versions)
for an update request. For an unhealthy tower installation, use
[tower recovery](codex-tower-installation.md#recover-a-codex-tower-installation).
For other installations, relay the status next step and get approval before running it
or `install --repair`, which can run several steps. Follow
[Before take-over](#before-take-over) for a split install and relay the final state.

Update validates the fetched tree before advancing the recorded origin branch. Dirty tracked or untracked files, unexpected checkout changes,
and divergent updates stop it. After a manual pull of the registered branch,
`install --update` fetches again and can advance beyond the pulled revision.
Local commits still stop it. Preserve changes in a development checkout.
Use the approved status step, `install --repair`, or
[tower recovery](codex-tower-installation.md#recover-a-codex-tower-installation)
to keep those commits before returning to the recorded revision. Repair missing Ruby records by
running `bin/install` with Ruby 3.4 or later. Maintenance uses registered selections;
change hosts or towers through installation first. For installations without
Codex towers, a known interrupted update completes on the next installation or update run.

For a native Antigravity plugin at `~/.gemini/config/plugins/shaka`, verify it offline from a trusted checkout with
`ruby TRUSTED_DIR/bin/install --directory ~/.gemini/config/plugins/shaka --verify` (or `--status`) so unverified
plugin code does not run first. For an official GitHub install, update with
`agy plugin install https://github.com/shakacode/shaka`. For other sources, repeat
the original install command.

Doctor reads recorded identity and verification rechecks it.
Project settings use [repository migration](migration.md).

## Teams and forks

Follow the [agent procedure for forks](installation.md#install-from-a-personal-fork)
for fork installation and updates. Share the [fork guide](https://github.com/shakacode/shaka/blob/main/docs/fork-and-hack.md)
with people setting up their own fork.
Keep local `.git` installation records per machine. For forks or SSH origins, register the exact `--repository URL` and optional `--branch NAME`.
Publish upstream integrations separately before updating.

## PR trials

Use [PR trials](https://github.com/shakacode/shaka/blob/main/docs/trying-pr-versions.md)
for intentional evaluation without replacing the default links.
