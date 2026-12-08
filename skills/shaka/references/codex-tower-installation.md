# Maintain a Codex tower installation

Use `update-check` for advisory checks on Codex tower installations.

## Stop a scheduled install before using Codex towers

Use [the schedule stop steps](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#stop-a-scheduled-check)
for any `install --update` schedule, letting active installers finish. Run
`install --status` and follow [recovery](#recover-a-codex-tower-installation)
if the installation needs repair.

## Use a daily check for Codex towers

When the maintainer requests a schedule change, use
[daily check setup](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#schedule-a-daily-update-or-check)
with `update-check` at the active helper's absolute path. Verify one scheduled run.

## Switch Codex tower versions

[Stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers)
and verify the active installation before reconciling owners.
If status shows drift or interruption, use [installation recovery](#recover-a-codex-tower-installation)
before selecting a revision. Ask the maintainer to finish active Shaka chats.
Inspect the incoming MCT and RCT instructions and prepare the separate
[branch commit](installation.md#install-an-inspected-branch-revision) or
[release checkout](official-installation.md#prepare-a-published-release).

Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change) around the switch.
Use the registered installer for a branch or
[choose the release installer](official-installation.md#choose-an-installer-for-a-release-switch).
Verify the installer and destination at their inspected SHAs. For a release,
[check project settings](#check-project-settings-for-a-release-switch).
Follow [the approved take-over check](#check-the-approved-take-over), then run
`bin/install --take-over --directory DIR --repository URL --branch BRANCH`.
Use `--release VERSION` in place of `--branch BRANCH` for a release. Verify the
installed SHA and links. Recheck release settings with the active helper before
resuming work and keep the previous checkout for rollback.

With approval, [move an existing check](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#move-an-installation-with-a-scheduled-check)
or [schedule a new one](#use-a-daily-check-for-codex-towers).

### Check the approved take-over

Obtain approval for the canonical destination path, full SHA, and the hosts,
links, and hooks in the [take-over inventory](official-installation.md#check-links-and-hooks).
Record approval in the current chat for interrupted recovery. After approval
and immediately before invoking take-over, inspect the inventory again. Compare
the source checkouts, recorded host skills, live links, and hooks with the
approved inventory. Recheck the canonical path, inspected full HEAD SHA, and
cleanliness of every source checkout that supplies affected links, the
destination, and the invoking installer. If anything changed, preserve records
and links and get approval after inspecting the new state.

### Preserve owners when tower rules may change

Before changing the revision tower links load, compare both revisions' MCT and RCT instructions.
Apply these checks if the rules may differ or compatibility is uncertain.

1. Ask the maintainer to pause new setups. Let existing reservations complete
   with their recorded owners. If the active revision already changed, use the
   verified owner set from before the change. If that evidence is missing,
   keep setup paused and ask the maintainer to restore a verifiable installation.
   Otherwise have the existing master reconcile every reserved or registered
   owner under the source rules. Apply
   [legacy ownership verification](#verify-legacy-ownership) to an older
   registration. For current records, use **Coordinate through existing
   owners** in `$mct`.
   Record the verified repository IDs and owner chats across hosts. If any
   owner cannot be verified, keep setup paused and report the blocker before the
   active revision changes.
2. After verifying the new installation and any release settings, reload
   `$mct` in the existing master. Verify receipts, completion, and sidebar state
   for the same owners recorded before the move. If an acknowledgment, owner,
   or the full owner set cannot be verified, report it and keep setup paused.
   Resume only after the master confirms the same owners.

### Verify legacy ownership

Read the matching native acknowledgment from the original master and owner
chats and verify the owner's title and pin. Tie the historical registration to
the current verified GitHub repository ID with a trusted historical record
showing that ID. When that evidence is missing, ask the maintainer to confirm explicitly
that the same previously acknowledged chat owns that repository ID. Record the
confirmation in the master chat for both sides of the switch. A name or current
origin alone is insufficient. If the acknowledgment or confirmation is
unverifiable, keep setup paused.

### Check project settings for a release switch

Before moving any links, confirm the incoming helper passes the
[project settings checks](migration.md#project-settings-check-criteria)
for each Shaka project affected by the links or hooks that will move. Confirm
the complete project list with the maintainer if the current workspace does
not establish it. If the list is uncertain or a check fails, keep the current
installation in place.

## Recover a Codex tower installation

Pause setup and [stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers).
Read status again. Get approval for each recovery action and recheck status
afterward. Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change)
around any revision change. If the checks are unavailable, keep setup paused
and ask the maintainer how to restore a verifiable installation.

Check all status findings for a pending revision (B7) before any write. Show
the recorded SHA, pending SHA, and current HEAD. Ask the maintainer which
revision to restore and keep setup paused. Preserve the records, staging
checkout, and links while they decide. If Ruby is missing, use a trusted Ruby
3.4 or later for read-only `ruby DIR/bin/install --status`. If HEAD already
changed and the rules may differ, verify the owners before resuming setup.

For missing Ruby (B8), run read-only status with trusted Ruby 3.4 or later.
On a clean dedicated checkout at its recorded SHA, use that Ruby and approval
to run `bin/install`. For a development checkout, use take-over below.
Use [switching tower versions](#switch-codex-tower-versions) for any revision change.

Before recovery take-over, follow the
[link and hook checks](official-installation.md#check-links-and-hooks) and apply the
[ownership checks](#preserve-owners-when-tower-rules-may-change) before and after
the move. For a release destination, including a pinned C5
destination, [check project settings](#check-project-settings-for-a-release-switch)
with the incoming helper before moving links or restoring a record. Follow
[the approved take-over check](#check-the-approved-take-over) before each invocation.
Check the resulting record, exact SHA, and affected links after take-over. For a release,
recheck project settings with the newly active helper. Keep setup paused until
project settings and any required ownership checks pass.

For split records (C5), verify the destination's recorded SHA and which
checkout supplies each link. Verify owners under their active rules. Approved
take-over can reunite the records before combined status passes.

After an interrupted take-over, verify the destination path and full HEAD SHA
against the original approval, even if its installation record is complete.
If the approval is missing or either value differs, report the mismatch and
preserve records and links. To choose a different revision, use the
[version switch procedure](#switch-codex-tower-versions) from a verified installation.

Compare the destination record and live links with the expected hosts and
skills in the approved inventory. If all match, verify the installed SHA and
apply the post-move settings and ownership checks. Keep any retired source
record. If the destination or inventory is incomplete, report the current
HEADs, active and retired records, and link targets to the maintainer. Keep
setup paused and leave records and links in place. Restoring a record or
retrying requires maintainer direction and the
[approved take-over check](#check-the-approved-take-over).

For E1 or a development checkout with missing Ruby (B8), verify the source's
cleanliness, recorded SHA, and links when `install --verify` cannot run. Follow the
preparation, take-over, and verification in [switching versions](#switch-codex-tower-versions).
Run the verified installer with trusted Ruby 3.4 or later.

For an install inside a linked worktree (C3), leave migration to the maintainer.
Apply the ownership checks around any revision change.

For a checkout behind its record (B11), verify that the proposed fast-forward
targets the full recorded SHA. Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change)
around the in-place revision change. Leave HEAD in place if a source owner
cannot be verified. After the approved fast-forward, check status and verify
the installation before the post-move ownership check and setup resumption.

For a manual pull (B1), inspect both revisions. With compatible tower rules,
a clean checkout, and approval, preserve the pulled HEAD in a separate
checkout. Run `git reset --keep RECORDED_SHA` in the registered checkout and verify it
before choosing an inspected revision. If rules may differ, keep setup paused
and ask the maintainer how to restore a verified installation.

For staging-only B7 at the recorded SHA, confirm the updater has stopped.
With approval, run the dedicated checkout's `bin/install`. If it hosts
development, keep its branches and worktrees. Verify `.git/shaka-update-staging`
names the updater's clean, detached worktree with no host links into it or
commits absent from existing refs. Get approval to remove only that worktree.
With the installer stopped and no pending SHA, recheck the marker and recorded HEAD.
Run `git -C DIR worktree remove STAGING` without force. Remove the unchanged marker
after Git succeeds. On failure preserve what remains and ask the maintainer.
Confirm B7 clears and `install --verify` passes, allowing a development warning.
