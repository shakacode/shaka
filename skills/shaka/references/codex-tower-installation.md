# Maintain a Codex tower installation

Read this procedure for installation, version changes, or repair that affects
Codex tower skills. Use `update-check` for advisory checks.

## Stop a scheduled install before using Codex towers

Stop any existing `install --update` schedule without interrupting the
installer. Follow
[the schedule stop steps](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#stop-a-scheduled-check).
Afterward, read `install --status`. Use
[installation recovery](#recover-a-codex-tower-installation)
if the installation needs repair before setup or ownership reconciliation.

## Use a daily check for Codex towers

Set up, enable, or move a check only when the maintainer requests the schedule
change. Leave a stopped installer disabled until that request.
Use the [daily check setup](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#schedule-a-daily-update-or-check)
to schedule `update-check` at the active helper's absolute path. Verify one
scheduled check.

## Switch Codex tower versions

[Stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers)
and verify the active installation before reconciling owners.
If status shows a mismatch or interrupted update, follow
[installation recovery](#recover-a-codex-tower-installation)
to restore the recorded installation before selecting another revision.
Ask the maintainer to finish active Shaka chats. Identify the incoming revision
and inspect its MCT and RCT registration instructions. Prepare a separate
checkout at the [inspected branch commit](installation.md#install-an-inspected-branch-revision)
or [published release](official-installation.md#prepare-a-published-release).

Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change)
before and after the switch.
Follow the [link and hook checks](official-installation.md#check-links-and-hooks).
Use the registered installer for a branch. For a release,
[choose the release installer](official-installation.md#choose-an-installer-for-a-release-switch).
Verify the installer and destination at their inspected commits.
For a release, [check project settings](#check-project-settings-for-a-release-switch).
Follow [the approved take-over check](#check-the-approved-take-over).
Run the verified installer's
`bin/install --take-over --directory DIR --repository URL --branch BRANCH`.
Use `--release VERSION` in place of `--branch BRANCH`
for a release.
Verify the installed SHA and links, and keep the previous checkout for
rollback. For a release, recheck project settings with the newly active helper
before resuming held work.

If the maintainer wants an advisory schedule at the active helper, use
[daily check setup](#use-a-daily-check-for-codex-towers) to replace a stopped
installer. To retarget an existing check with approval, follow
[move a scheduled check](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#move-an-installation-with-a-scheduled-check).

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

Before any switch or recovery action that changes the revision loaded by tower
links, compare the MCT and RCT registration instructions at the two revisions.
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
   `$mct` in the existing master. Require the same receipt, completion, and
   sidebar checks and compare the full owner set with the set recorded before
   the move. A missing or mismatched acknowledgment, an unverifiable owner,
   or a different owner set keeps setup paused. Report what could not be
   verified to the maintainer. Resume setup only after the master confirms
   the same owners.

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

Pause setup and [stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers)
before any repair. Inspect status again after the job has stopped. Run one
approved recovery action at a time and verify status after each action. If a
status command changes the active revision, use the
[ownership checks](#preserve-owners-when-tower-rules-may-change) before and
afterward. If you cannot apply the checks, keep setup paused and ask the
maintainer how to restore a verifiable installation.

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

For C3, preserve the linked worktree and leave migration to the maintainer.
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

If B7 names only a temporary checkout and HEAD matches the recorded SHA,
confirm the updater has stopped. Run the registered checkout's `bin/install`
with approval. Verify the installation and any required ownership checks before
resuming setup.
