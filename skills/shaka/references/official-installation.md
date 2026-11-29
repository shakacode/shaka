# Official installation

Use this procedure when handling an official Shaka installation, update, or
verification request. For people who want to run the commands themselves, share
[Install Shaka manually](https://github.com/shakacode/shaka/blob/main/docs/manual-installation.md).
Require Ruby 3.4 or later, Git, and authenticated GitHub CLI; see
[prerequisite details](installation.md#prerequisites). Shaka records its own Ruby
and ignores project Ruby and Bundler settings. Never edit the dedicated checkout.

## Install

Route the request before cloning:

- **Verified release checkout** (such as the verified-checkout switch prompt): follow
  [Install a published release](#install-a-published-release), skipping its clone recipe
  and running its take-over steps directly.
- **Named release version**: follow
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
The installer refuses `~/.agents/` and every directory under it, where settings live. An install
registered there refuses every action. Follow [Before take-over](#before-take-over), run the
command its message names, then tell the user
the old checkout can be deleted. Never delete it for them. When the message names a decision instead, show it
to the user; never move the default location's contents yourself.
Use the registered helper to preserve an existing installation’s chosen path; the default applies to new installations.
Keep it for direct links and develop separately. `~/agent-tools/shaka` is an optional example.
Every action refuses a checkout that is itself a linked worktree. Show the user the step that refusal ends with,
and run neither that step nor the registered helper's status for it.
Installation refuses a checkout with linked worktrees or extra local branches; verify and update warn.
To move links off such a development clone, follow [Before take-over](#before-take-over)
and run the take-over its message names. When it names commands that
remove worktrees or branches instead, show them to the user. Never delete the checkout's branches or worktrees
for the user.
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
Add `--with-mct` for the Codex master, `--with-rct` for its repository tower,
or `--with-claude-towers` for Claude towers. Codex flags are independent; both
may be selected. Default installation includes only Shaka.
If an older installer lacks a tower flag, update Shaka first, then run
`bin/install` to select that tower.
Use installer-owned or root-owned protected files and directories, without group
or world write access. Reinstallation preserves recognized towers and registered hosts.
Ask the user to start a new chat and look for **Shaka**. If the list is stale,
ask them to restart the host. Tower flags apply
to every selected host; install hosts separately when their roles differ.
For an existing permission error, remove group/world write access from the named
paths you own, or select a protected location. Preserve file contents and executable bits.

## Before take-over

Before any take-over, record the active checkout, origin, branch or release,
commit, linked hosts and skills directories, and any Shaka Claude Code or
Antigravity `SessionStart` hook. Take-over moves every registered link of the checkout
it replaces. If a hook follows one of those links, it runs the
incoming source when a chat starts. Explain which links and hooks are affected.
If the request covers only one host and another host's link would move, get
the user's approval for the wider change before running take-over.

## Verify and update

### Install a published release

First verify that `vVERSION` is a published GitHub release (not a draft or
prerelease, unless the user explicitly requested a tag or prerelease); this
applies to named-release installs, compatibility previews, and reused preview
checkouts alike.

Prepare a dedicated detached tag checkout `DIR` with no local branch refs (the
installer requires a detached HEAD and refuses extra local branches):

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

Do not use `git clone --branch vVERSION`: when the remote also has a branch with
that name, clone creates a local branch that can remain after detach and make
installation refuse the checkout. On Windows, run the block above in Git Bash (or
another POSIX shell) with the Windows `git clone` line-ending flags from
[Install](#install) above.

Confirm `git -C DIR branch --show-current` prints nothing and
`git -C DIR for-each-ref --format='%(refname)' refs/heads/` is empty (do not use
`git branch --list`, which can print a detached-HEAD line). Inspect the
checked-out files and record `git -C DIR rev-parse HEAD` for reuse by preview
and take-over.

On native Windows (PowerShell or cmd), start whichever `bin/install` command
below you run as `RUBY --disable-gems --disable-rubyopt …\bin\install` using the
absolute path to Ruby 3.4 or later.

- **First installation:** run
  `DIR/bin/install --release VERSION --directory DIR --agent HOST` (or pass
  `--skills-dir SKILLS_DIR` for a custom skills directory).
- **Switching from an existing installation:** follow
  [Before take-over](#before-take-over), prepare `DIR` above (or reuse a
  verified preview checkout), confirm from outside `DIR` that
  `git -C DIR rev-parse HEAD` still matches both the recorded commit and the
  official remote tag's commit (preferring `refs/tags/vVERSION^{}` over
  `refs/tags/vVERSION` from `git ls-remote`) and that
  `git -C DIR status --porcelain --untracked-files=all --ignored` is empty, then run
  `bin/install --take-over --directory DIR --release VERSION` (add
  `--skills-dir SKILLS_DIR` when replacing a custom-only install, and
  `--repository URL` when the destination origin differs from the previous
  installation's recorded URL). Prefer the currently registered installer's
  `bin/install` when that checkout accepts `--release`; otherwise (typical pilot
  cutover) run `DIR/bin/install` after the outside cleanliness check above. When
  switching as part of a repository cutover or settings migration, confirm the
  applicable team or individual check under
  [Preview a project against a target release](migration.md#preview-a-project-against-a-target-release)
  passes with the target helper before running `--take-over`, and again with the
  newly active installation afterward (before resuming any held work).

The installer selects `refs/tags/vVERSION`, checks the declared version, and records
its commit in a detached checkout. `--branch` and `--release` are mutually exclusive.
Tags missing the release-installation module are refused before host links change.
Source installations without either flag retain the pilot's `main` default.
New gem installations select their own version. To reuse an existing custom installation,
run its registered helper or pass `--directory DIR`; installation there keeps its source
selection. An explicit repository or branch overrides the gem default.
To roll back, [restore the saved installation](installation.md#restore-the-saved-installation).
Keep both checkouts so active chats can use the previous helper. Release `install --update` checks
that the remote tag still resolves to the recorded commit; it never advances to `main`
or another release. A missing or moved tag fails. `update-check` reports the local pin,
without checking for newer releases.

### Maintain a branch installation

The installer prints an update reminder for every host and custom skills directory.

`update-check` compares the checkout's HEAD commit with its registered origin branch from any folder. `drift` means
the checkout moved; its guidance says whether `install --update` can record the move. An `unknown` result names its reason.
For 23 hours after a GitHub comparison, `update-check` repeats that answer with its `checked_at` time while HEAD,
the recorded revision, and the compared branch stay the same.
`bin/install --agent claude` and `--agent antigravity` add a `SessionStart` hook that reports the saved `update-check`
answer when each chat starts (`~/.claude/settings.json` or `~/.gemini/config/hooks.json`); `--no-session-hook` removes
it, and `install --update` leaves it unchanged.
For a request to update Shaka automatically or every day, say that Shaka never
installs updates on its own, then follow [keep Shaka up to date](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md)
to offer a scheduled `install --update`, a daily check, or this hook in Claude Code or Antigravity.
Use the registered helper at its literal absolute path (see
[Antigravity setup](https://github.com/shakacode/shaka/blob/main/docs/coding-agents.md#antigravity) for Antigravity
approval matching):

```bash
/path/to/shaka/skills/shaka/scripts/shaka install --verify
/path/to/shaka/skills/shaka/scripts/shaka update-check
/path/to/shaka/skills/shaka/scripts/shaka install --update
```

Verification checks checkout identity, cleanliness, links, and Ruby without changes.
When verification or update refuses, except for a linked-worktree refusal (show its step instead),
or the user asks which install is in use, run the registered helper's `install --status`
(`--json` for tools) and relay its state, location, and next step. When the helper stops because
its recorded Ruby is unavailable, run `ruby DIR/bin/install --status` with Ruby 3.4 or later instead.
Status is read-only and offline; run the next command it names only with the user's approval.
`install --repair` runs the next commands status names that repair can run, until a decision
remains. Check status first. If repair will run take-over to reunite a split
installation, follow [Before take-over](#before-take-over). Run repair only with
the user's approval and relay its final state.
Update validates the fetched tree before advancing the recorded origin branch. Dirty tracked or untracked files, unexpected checkout changes,
and divergent updates stop it. After a manual pull of the registered branch,
`install --update` records the pulled revision; local commits still stop it. Preserve changes in a development checkout;
do not reset them to make installation succeed, except through the step status names or `install --repair`, which keep them on a branch first. Repair missing Ruby records by
running `bin/install` with Ruby 3.4 or later. Maintenance uses registered selections;
change hosts or towers through installation first. A known interrupted update
completes on the next installation or update run.

Ask the user to finish active Shaka chats before updating the linked checkout. Doctor reads recorded identity;
verification rechecks it. Project settings use [repository migration](migration.md).

## Teams and forks

Follow the [agent procedure for forks](installation.md#install-from-a-personal-fork)
for fork installation and updates. Share the [fork guide](https://github.com/shakacode/shaka/blob/main/docs/fork-and-hack.md)
with people setting up their own fork.
Keep local `.git` installation records per machine. For forks or SSH origins, register the exact `--repository URL` and optional `--branch NAME`.
Publish upstream integrations separately before updating.

## PR trials

Use [PR trials](https://github.com/shakacode/shaka/blob/main/docs/trying-pr-versions.md)
for intentional evaluation without replacing the default links.
