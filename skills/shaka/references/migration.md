# Migrate repository configuration

## Preview a project against a target release

To check a project's settings before switching installations, prepare the detached
tag checkout via
[Install a published release](official-installation.md#install-a-published-release)
(stopping before `bin/install`), then apply the
[Project settings check criteria](#project-settings-check-criteria) below with
that checkout's helper.

### Project settings check criteria

Invoke the chosen helper as described under
[Migrate an older contract](#migrate-an-older-contract) below (for an already
active installation, use its installed `shaka` helper directly), then run:

- **Team settings:** `seam check --root PROJECT --ref DEFAULT_SHA` in a clean
  checkout at that commit with no selected preview. Require
  `validation.mode: trusted/ref` for `DEFAULT_SHA` with no `warnings` key in the
  JSON output unless the maintainer explicitly accepts a reported warning (do not
  treat a working-tree `shaka doctor --brief` alone as proof; an exploratory check
  with a selected settings preview can report `preview/local`, which does not
  satisfy a cutover or switch).
- **Individual settings:** `seam private check --root PROJECT --ref DEFAULT_SHA`
  in the local working copy holding those settings, requiring
  `validation.mode: private/local` with no `warnings` key in the JSON output
  unless the maintainer explicitly accepts a reported warning.

## Migrate an older contract

For an ordinary settings migration with an already suitable installed Shaka,
use that trusted installed helper and skip the separate checkout and
installation switch below (still coordinate the pause below if any installation
in use rejects the merged contract). For a release cutover, prepare a separate
detached tag checkout using the clone, detach, and inspection steps under
[Install a published release](official-installation.md#install-a-published-release)
(stop before `bin/install`) while the previous installation stays active, and
report its `HEAD` commit so the user can pin it at switch time. Use
the absolute path to that checkout's
`skills/shaka/scripts/shaka` and set `SHAKA_RUBY` to the absolute path to Ruby
3.4 or later for each POSIX-launcher invocation. On native Windows, invoke
`RUBY --disable-gems --disable-rubyopt …\skills\shaka\scripts\shaka.rb` with
that same absolute Ruby path so project Ruby and `RUBYOPT` cannot select an
older interpreter.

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
   `trusted/ref`, and after affected users no longer need the old paths, remove
   obsolete adapters in a follow-up PR. When this migration also switches
   installations, wait until that switch finishes before the cleanup PR. The
   optional paths are `validate-local` and `trigger-hosted-ci`.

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

An older installation rejects trusted policy when the merged contract introduces
renamed keys, drops command-path mappings, or otherwise fails its validation
(including removal-only changes that older installations still reject). Ask the
maintainer which installations still run this repository (other machines and
teammates are not visible from the checkout). Whenever any would reject the
merged contract, or compatibility is unknown:

- Finish running affected tasks on those installations and hold new ones before
  merging the settings PR.
- Record that hold as a `before merge` row in `steps_besides_merging` (even when
  the edit would otherwise list `none`), and include the single `after merge`
  recovery row below.
- This pause and recovery check are agent guidance; Ruby does not enforce them.

Standard `steps_besides_merging` rows (used once per settings PR):

- **Hold row** (when an installation in use would reject the merged contract or
  compatibility is unknown):
  - **When:** `before merge`
  - **Step:** Finish running affected tasks and hold new ones until the settings
    PR merges and affected installations are ready.
  - **Who:** Maintainer coordinating the settings PR.
  - **Where:** Every machine running an incompatible installation (or all
    machines when unknown).
  - **Verify:** Maintainer confirms affected active tasks finished and no new
    tasks will start on affected installations until recovery passes.
- **Recovery row** (whenever an update or compatibility hold applies):
  - **When:** `after merge`
  - **Step:** Update Shaka where compatibility requires it (installations known
    to accept the merged contract need no reinstall; treat unknown compatibility
    as requiring an update; official branch installations staying on a branch:
    `shaka install --update`; switching to an official published release from a
    branch or earlier pin: switch using
    [keep a tested release](https://github.com/shakacode/shaka/blob/main/docs/manual-installation.md#keep-a-tested-release);
    fork installations: update from the recorded fork source via
    [keep your fork current](https://github.com/shakacode/shaka/blob/main/docs/fork-and-hack.md#keep-your-fork-current)
    without switching origins unless the maintainer chooses to).
  - **Who:** Everyone running Shaka on this repository.
  - **Where:** Each machine with an installation.
  - **Verify:** The active (or updated) helper passes the applicable team or
    individual check under
    [Project settings check criteria](#project-settings-check-criteria) for the
    merged default-branch SHA (`MERGED_SHA`).

Merge the PR only after the target settings, tracked wrappers, affected local
checks, and any required pause above complete. After merge, during a release
cutover, confirm the target helper passes the applicable check under
[Project settings check criteria](#project-settings-check-criteria) for
`NEW_DEFAULT_SHA`; only after that check passes, update or switch each affected
installation according to the `after merge` recovery row above (for an
explicitly selected official pinned-release switch, prepare a fresh official
checkout through
[Install a published release](official-installation.md#install-a-published-release)
and remove any temporary preview checkout once no longer needed). After any
installation update or switch (or after merge when none applies), complete the
`after merge` recovery row check with the active (or updated) helper for
`NEW_DEFAULT_SHA`; only then resume any held work once affected installations
are ready.

Keep `version: 1` for configurations supported by Shaka 1.x. Apply the
[published compatibility policy](https://github.com/shakacode/shaka/blob/main/docs/migration.md#what-stays-compatible-in-1x)
when planning a change to the contract.

Finish by reporting the installed revision, configuration changes, and any
active tasks still using a previous installation.

The old `swift` setting skipped CI review after a different-provider local review.
Migration uses `one` to preserve its CI backstop; choose `none` explicitly if you
want local review alone to satisfy review, regardless of provider.
