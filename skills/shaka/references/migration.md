# Migrate repository configuration

## Preview a project against a target release

To check a project against a target release without changing the active
installation, prepare a separate detached tag checkout via
[Install a published release](official-installation.md#install-a-published-release)
(stop before `bin/install`), then run its helper with the criteria below.

### Project settings check criteria

Invoke a separate checkout's helper as described under
[Migrate an older contract](#migrate-an-older-contract) (for an active
installation, use its installed `shaka` helper directly):

- **Team settings:** `seam check --root PROJECT --ref DEFAULT_SHA` using the
  verified current default-branch commit in a clean checkout with no selected
  preview. Require `validation.mode: trusted/ref` for that exact `DEFAULT_SHA`
  with no `warnings` key unless the maintainer explicitly accepts it
  (`preview/local` or working-tree `shaka doctor --brief` does not satisfy
  cutover or recovery).
- **Individual settings:** `seam private check --root PROJECT --ref DEFAULT_SHA`
  in the local working copy holding those settings. Require
  `validation.mode: private/local` with no unaccepted `warnings` key.

## Migrate an older contract

For an ordinary settings migration with an already suitable installed Shaka, use
that trusted installed helper and skip the separate checkout and installation
switch below. For a release cutover, prepare a separate detached tag checkout
via [Install a published release](official-installation.md#install-a-published-release)
(stop before `bin/install`) while the previous installation stays active. Use
the absolute path to that checkout's `skills/shaka/scripts/shaka` with
`SHAKA_RUBY` set to the absolute path to Ruby 3.4 or later (on native Windows,
invoke `RUBY --disable-gems --disable-rubyopt …\skills\shaka\scripts\shaka.rb`).

In this section, "the helper" is the target helper for a release cutover and
otherwise the trusted installed helper. Run the helper's `seam migrate --root ROOT
--from-ref OLD_DEFAULT_SHA` to preview the migration of `.agents/shaka/config.yml` at
that commit. If that
file is absent, follow the converter steps in the changelog's breaking-changes entry.
Inspect every retained, moved, retired, and blocking field before
adding `--apply`. Settings the current contract accepts carry over unchanged, but
`--apply` rewrites the YAML, so restore any comments before committing. An existing
`.agents/shaka.md` stays as it is. It does not infer missing commands, review policy,
or merge authority. See the [migration checklist](https://github.com/shakacode/shaka/blob/main/internal/fleet.md#migration-checklist).

Older keys are deliberately rejected during this pilot:

| Old field | Replacement |
| --- | --- |
| `review.ci_review_agents`, `review.check`, `review.github_action_check` | `review.ci_review_jobs` |
| `review.reviewers`, `review.local_reviewers` | `review.local_review_agents` |
| `review.local_review_agents[].model_family`, `review.local_review_agents[].provider` | `review.local_review_agents[].cli` |
| `review.pace` | `review.ci_review_wait`; `swift` becomes `one`, `thorough` becomes `all` |
| `recovery.workspace_path`, `recovery.publish_locations`, `wip.include_locations` | `wip.include_checkout_path`; migration preserves the boolean value |
| `plan` | Point to the requirements document from `AGENTS.md` |
| YAML `commands` mapping | Fixed `.agents/shaka/bin/` scripts |
| `protection`, `trusted_actions`, `merge.method`, `merge.release` | Live GitHub settings, workflow files, or the repository's actual security tooling |
| `merge.auto_max_review_floor` | `merge.auto_merge_max_risk` (default `low`); move the paths its floors held into `high_risk_areas` or `medium_risk_areas`, then remove the old key |
| `pr_description.human_review_floors` | `high_risk_areas` for paths that must reach a person, or `medium_risk_areas` for paths that raise the risk to medium; remove the old key |

For the old command-path mapping, migrate in this order:

1. With the previous Shaka still installed, prepare the mapping-free YAML and fixed
   scripts. Preserve adapters at old paths. Where old and new roles conflict,
   make both run the stricter checks until the new contract is trusted.
2. In the fresh checkout used for the target checks below, verify the retained
   adapters and validate using the previous installation's helper and old trusted SHA.
   Both validations must pass before the migration PR merges through normal gates.
3. After the merged default-branch SHA verifies with the helper as
   `trusted/ref`, and after affected users no longer need the old paths (and any
   installation switch finishes), remove obsolete adapters in a follow-up PR.
   The optional paths are `validate-local` and `trigger-hosted-ci`.

Before merging any shared settings migration, run `seam check --root ROOT --ref PR_SHA`
with the helper in a fresh checkout of the exact PR commit.
It applies the commit rules the post-merge check uses, including fixed wrapper
modes, symlink targets, and files the settings name. Treat the result as a
diagnostic only: `PR_SHA` is a candidate. Disregard the report's `trusted/ref` mode
and `grants_policy: true`; policy still comes only from the verified default-branch
SHA. Resolve or get explicit maintainer acceptance for any reported `warnings`
key before merging. The helper does not check retained adapters; check each with
`git ls-tree PR_SHA -- PATH` and require mode `100755` on the file, or on the
tracked executable a relative in-repository symlink resolves to.
Review moved wrappers and run the affected local checks. Run a
`trigger-hosted-ci` wrapper only as part of an authorized CI run.

### Coordinate incompatible settings changes

Ask the maintainer which installations still run this repository. Whenever any
would reject the merged contract (renamed keys, dropped command-path mappings,
or other validation failures) or compatibility is unknown, finish affected tasks
and hold new ones before merging, and include both `steps_besides_merging` rows
below once per settings PR (agent guidance; Ruby does not enforce the hold):

- **Hold row (`before merge`):**
  - **Step:** Finish running affected tasks and hold new ones until the settings
    PR merges and affected installations are ready.
  - **Who:** Maintainer coordinating the settings PR.
  - **Where:** Affected machines (or all machines when compatibility is unknown).
  - **Verify:** Maintainer confirms affected tasks finished and new tasks are held.
- **Recovery row (`after merge`, whenever an update or hold applies):**
  - **Step:** Update Shaka where needed (installations known to accept the
    merged contract need no reinstall; branch installs: `shaka install --update`;
    official release switches: [keep a tested release](https://github.com/shakacode/shaka/blob/main/docs/manual-installation.md#keep-a-tested-release);
    forks: update from the fork without switching origins unless chosen).
  - **Who:** Everyone running Shaka on this repository.
  - **Where:** Each machine with an installation.
  - **Verify:** The active (or updated) helper passes
    [Project settings check criteria](#project-settings-check-criteria) for
    `NEW_DEFAULT_SHA`.

Merge only after the target settings, tracked wrappers, affected local checks,
and any hold above complete. After merge, during a release cutover, confirm the
target helper passes
[Project settings check criteria](#project-settings-check-criteria) for
`NEW_DEFAULT_SHA` before switching installations (removing any temporary preview
checkout afterward). After merge (and after any installation update or switch),
always confirm the active helper passes
[Project settings check criteria](#project-settings-check-criteria) for
`NEW_DEFAULT_SHA`, completing any `after merge` recovery row before resuming
held work.

For a change that stays within Shaka 1.x, keep `version: 1`. Apply the
[published compatibility policy](https://github.com/shakacode/shaka/blob/main/docs/migration.md#what-stays-compatible-in-1x)
when planning a change to the contract.

### Migrate reviewer entries to version 2

A version 1 contract names each local reviewer with `provider` and
`model_family`. Version 2 names the `cli` and derives the model provider from it, and
`seam check` refuses a version 1 contract with a pointer here. Select the verified
Shaka 2.x helper by absolute path. Run it with `seam migrate --root ROOT`
to preview the rewrite, then add `--apply` to
write `version: 2`. The rewrite maps each supported `provider`/`model_family` pair to
`cli` (`google`/`gemini` becomes `agy`), drops `provider`, and updates single-line block
`checkpoint.reviewer` or `pr_description.opening_check.reviewer` values, keeping
comments, key order, and every other key. It refuses an unsupported pair, flow-style
(`{...}`), or multiline layout without writing; migrate those by hand (for example,
`reviewer: codex` for `checkpoint.reviewer`, or `reviewer: agy` for
`pr_description.opening_check.reviewer`).

For an individual setup, pass the verified default commit with `--ref DEFAULT_SHA`
to both migration commands. After applying, run
`seam private inspect --root ROOT --ref DEFAULT_SHA` to validate the private
contract and [refresh its recovery copy](repository-setup.md#refresh-a-private-recovery-copy).

After `--apply`, `seam check --root ROOT --local` verifies the rewritten
shared contract; fix anything it reports before committing. To exercise the committed
v2 settings before adoption, run `seam preview start --root ROOT --settings-ref
SETTINGS_SHA --ref DEFAULT_SHA` with the verified 2.x helper. It checks the v1
default in memory and selects the committed v2 settings for the task. The preview
grants no merge authority.

Repositories that copied the packaged Claude review workflow need the same
update it carries: match the
attestation's `PROVIDER` field and the `shaka:local-reviewers` marker's `PROVIDERS`
field instead of an `anthropic/` prefix. Then follow
[Coordinate incompatible settings changes](#coordinate-incompatible-settings-changes):
installations still on Shaka 1.x reject a version 2 contract.

The machine reviewer list (`~/.agents/shaka/local-reviewers.yml`) is shared by
every installation under that home directory and is left in place by `seam migrate`.
Upgrade or hold all 1.x tasks that read it, including those in repositories
with unchanged settings. With those tasks held, update it by hand: replace
`provider` and `model_family` with `cli`, keeping `model` and `effort` as
fills where the repository leaves them unset. A machine entry matches a
repository entry on `cli`, and on `model` when the repository names one.

Finish by reporting the installed revision, configuration changes, and any
active tasks still using a previous installation.

The old `swift` setting skipped CI review after a different-provider local review.
Migration uses `one` to preserve its CI backstop; choose `none` explicitly if you
want local review alone to satisfy review, regardless of provider.
