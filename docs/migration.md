# Update Shaka

<a id="what-stays-compatible-in-1x"></a>

## What stays compatible in 2.x

Shaka 2.x accepts valid `.agents/shaka/config.yml` files written for an earlier
2.x release. It keeps the meaning of their settings and the standard
`.agents/shaka/bin/` command paths. The YAML field `version: 2` identifies the
configuration format. It stays `2` as you update between 2.x releases. To move
settings written for 1.x, see [move 1.x settings to 2.0](#move-1x-settings-to-20).

Shaka 2.x preserves the options and behavior documented in the public guides
for `/shaka` (`$shaka` in Codex) and for the commands in this table.

| Command | What you use it for |
| --- | --- |
| `shaka install`, `shaka-install` from the gem, or `bin/install` in a clone | Install, update, verify, repair, or check the installation |
| `shaka doctor` | Check the installation and the project's setup |
| `shaka update-check` | See whether a branch install is behind, or which release is pinned |
| `shaka seam check` | Check team settings at a commit or in your working tree |
| `shaka seam private check` | Check individual settings |
| `shaka configure settings` | See the settings a task in this project uses |
| `shaka enforcement` | List which rules code enforces and which rely on the agent |

The helper's path inside an installation, `skills/shaka/scripts/shaka`, also stays
the same, so a scheduled update check keeps working.

Other `shaka` commands, such as `description`, `review run`, and `merge`, are
steps the Shaka workflow runs for your agent. So are commands a guide asks your
agent to run for you, such as `shaka companions`. Each release ships them together
with the skill that calls them, so a 2.x release can change them. Don't build
your own scripts on them. Development aids for people working on Shaka itself,
such as `shaka workflow` in [fork and hack](fork-and-hack.md), can change too.

A 2.x release can add optional settings or commands. A rename, removal, or
default change that breaks an existing 2.x configuration or a command in the
table requires a major release. A breaking change to the configuration also requires
a new YAML format version. The upgrade guide for a breaking release
will name the affected settings and show how to check the proposed changes before
switching. Before switching, your agent can check your settings and wrapper paths
with the target release.

## Update a branch installation

Shaka instructs your agent to check for updates and tell you when one is available.
Finish active Shaka chats, then ask:

```text
Update my Shaka installation
```

Start a new chat after updating.

An installation from your own fork updates that fork's branch. It does not
pull upstream by itself. Bring upstream changes in by
[syncing the fork](fork-and-hack.md#keep-your-fork-current) first.

## Move 1.x settings to 2.0

Shaka 2.0 names each local reviewer by the tool it runs. In
[`review.local_review_agents`](settings.md#reviewlocal_review_agents), `tool`
replaces each entry's `provider` and `model_family`, and Shaka works out the
provider from the tool. The settings file moves to `version: 2`. Shaka 2.0
refuses 1.x settings and names the command that updates them. Ask your agent:

```text
Migrate this repository's Shaka settings to 2.0
```

Your agent previews `shaka seam migrate` against the default branch, shows you
the proposed changes, and applies them in a settings PR. Applying rewrites the
YAML, so restore any comments you use. The migration stops at an entry whose
provider and model family no supported tool runs; choose that entry's tool yourself.

Shaka 1.x refuses `version: 2` settings, so everyone running Shaka on the
repository updates to 2.0 once the settings PR merges.

The migration leaves three files alone: your `~/.agents/shaka/config.yml` and
`~/.agents/shaka/local-reviewers.yml`, and an individual setup's uncommitted
`.agents/shaka/config.yml`. When one of them refuses an old reviewer entry, your agent
shows the edit and makes it once you agree: `tool` replaces `provider` and `model_family`,
as in `tool: claude`. Individual settings also move to `version: 2`; the two files in
your home directory keep `version: 1`. Update every Shaka installation on the machine
first, because Shaka 1.x refuses `tool` in the files your projects share.

## Check your projects against 1.0

```text
Preview this project's settings against Shaka 1.0.0 using the migration procedure in the official Shaka 1.0.0 tag and keep my active installation
```

Name any other projects you want checked. Your agent uses the target release in a
separate checkout to check the settings and confirm the command wrapper files are
executable. The preview leaves wrapper execution to your normal task checks. If
an individual setup fails, keep the current installation while you review the
reported errors. When every project passes, switch via
[keep a tested release](manual-installation.md#keep-a-tested-release) (or update
your branch or fork as usual).

## Move shared pilot settings to 1.0

```text
Preview a migration of this repository's shared pilot settings using the migration procedure in the official Shaka 1.0.0 tag. Keep my current installation and show me the proposed changes and blockers before applying
```

- For `.agents/shaka/config.yml` with retired keys, your agent previews
  `seam migrate` with the 1.0.0 helper against the project's current
  default-branch commit.
  Applying the migration rewrites the YAML, so restore any comments you use.
- For `.agents/agent-workflow.yml`, use the pinned converter in the
  [pilot changelog](https://github.com/shakacode/shaka/blob/b11f2f7d0d0cf3c7dd9ca78760a7a8c1eac708cb/CHANGELOG.md#removed).
  The preview identifies work you need to do before applying the conversion.

Review the settings PR and its checks. If any installation still in use would
reject the merged settings, finish active tasks and hold new ones before merging,
then update affected installations and confirm the active installation passes the
merged settings check before resuming held work.
