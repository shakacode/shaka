# Update Shaka

## What stays compatible in 1.x

Starting with the first stable release, Shaka 1.x accepts valid
`.agents/shaka/config.yml` files written for an earlier 1.x release. It keeps the
meaning of their settings and the standard `.agents/shaka/bin/` command paths.
The YAML field `version: 1` identifies the configuration format. It stays `1` as
you update between 1.x releases.

Shaka 1.x preserves the options and behavior documented in the public guides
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
with the skill that calls them, so a 1.x release can change them. Don't build
your own scripts on them. Development aids for people working on Shaka itself,
such as `shaka workflow` in [fork and hack](fork-and-hack.md), can change too.

A 1.x release can add optional settings or commands. A rename, removal, or
default change that breaks an existing 1.x configuration or a command in the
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

## Move reviewer settings to version 2

The version 2 settings name each local reviewer by its CLI in place of the
provider and model family. A helper that uses version 2 settings requires
migration for a version 1 contract. Choose a verified Shaka 2.x helper and use
its absolute path even if your current `shaka` still points to 1.x. Run
`seam migrate --root .` with that helper to preview the shared settings rewrite.
For individual settings, resolve the verified default-branch commit first and
pass `--ref "$TRUSTED_SHA"` to both the preview and apply commands. After
applying, run `seam private inspect --root . --ref "$TRUSTED_SHA"` with the same
helper and commit to verify the settings and refresh the recovery copy.
Private migration saves the live version 1 settings before replacing them.
Keep the settings and Git metadata on the same filesystem for atomic replacement.

With `--apply` the helper writes `version: 2`,
mapping each supported `provider`/`model_family` pair to `cli` (`google`/`gemini`
becomes `agy`), dropping `provider`, and updating single-line block
`checkpoint.reviewer` and `pr_description.opening_check.reviewer` values when present.
Review the plan first when an entry pairs a provider with a model family no
supported CLI runs. The automatic rewrite requires a plain `version: 1` line
and a block `local_review_agents` list with plain, unquoted `provider` and
`model_family` keys. The nested reviewer fields accept quoted keys in single-line
block mappings. If the tool refuses a layout, it leaves the file intact for a
manual edit (for example,
`reviewer: codex` for `checkpoint.reviewer`, or `reviewer: agy` for
`pr_description.opening_check.reviewer`). Set a `model` before migration for any
Grok or OpenRouter entry that relied on a task to supply one.

The packaged Claude review workflow recognizes the new review footer and can
use a local Claude review to shorten its hosted pass. Repositories keeping
the previous workflow still get a full hosted Claude review. Existing local
version 1 attestations still count for the revisions they cover. Follow the
hold-and-update coordination above for installations that need the new settings.
Finish other work on the checkout and keep its settings file closed for edits
while the migration runs.

`~/.agents/shaka/local-reviewers.yml` is shared by repositories and helpers
under the same home directory. Keep the old file while any Shaka 1.x tasks
using it are active. Before editing it, upgrade or hold those tasks in every
affected repository, including repositories that have yet to migrate. With
the affected work held, update the file by hand. Replace `provider` and
`model_family` with `cli`, keeping `model` and
`effort` where the repository leaves them unset. A machine entry without a
model can supply effort for any model under that CLI. A matching model-specific
entry takes precedence.
Resume held work only after its helper can read both its repository contract
and its home directory's reviewer list.

If you use individual setup preferences in `~/.agents/shaka/config.yml`, keep
that preferences file at `version: 1`. Convert its local reviewers to `cli`
entries and change any `checkpoint.reviewer` or
`pr_description.opening_check.reviewer` provider/CLI pair to the CLI name.
New individual setups copy these preferences into a version 2 repository contract.
