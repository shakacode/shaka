# Maintain a Codex tower installation

Use `update-check` for advisory checks on Codex tower installations.

## Stop a scheduled install before using Codex towers

Use [the schedule stop steps](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#stop-a-scheduled-check)
for any `install --update` schedule, letting active installers finish.

## Use a daily check for Codex towers

When the maintainer requests a schedule change, use
[daily check setup](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#schedule-a-daily-update-or-check)
with `update-check` at the active helper's absolute path. Verify one scheduled run.

## Switch Codex tower versions

[Stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers)
and read `install --status`. Use [installation recovery](#recover-a-codex-tower-installation)
for drift or interruption. Verify the active installation before reconciling
owners. Ask the maintainer to finish active Shaka chats.
Inspect the incoming MCT and RCT instructions and prepare the separate
[branch commit](installation.md#install-an-inspected-branch-revision) or
[release checkout](official-installation.md#prepare-a-published-release).
Keep any previous checkout with update staging for evidence. For rollback,
prepare a different checkout at the saved SHA if that marker remains.

Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change) around the switch.
[Choose a tower installer](#choose-a-tower-installer). For a release,
[check project settings](#check-project-settings-for-a-release-switch).
Follow [the approved take-over check](#check-the-approved-take-over). Verify the
installed SHA and links. Recheck release settings with the active helper before
resuming work and keep the previous checkout for rollback.

With approval, [move an existing check](https://github.com/shakacode/shaka/blob/main/docs/keep-shaka-up-to-date.md#move-an-installation-with-a-scheduled-check)
or [schedule a new one](#use-a-daily-check-for-codex-towers).

### Choose a tower installer

Inspect the revision that will run `bin/install`. It must support the selected
branch or release and `--approval-file`. Verify that it checks the approved
checkouts, SHAs, affected links, and any pending source record under the
take-over locks. Use the registered installer if it meets these conditions.
Otherwise select the incoming installer or another inspected checkout that does.
If none is available,
keep the current installation in place and tell the maintainer.

Use trusted Ruby 3.4 or later if the recorded Ruby is missing. The approval
file identifies the source and affected host folders. Keep the invoking commit
in the approved inventory.

### Check the approved take-over

For any tower take-over or retry, [choose a tower installer](#choose-a-tower-installer).
Obtain approval for the canonical source and destination paths and full SHAs,
and the hosts, links, and hooks in the
[take-over inventory](official-installation.md#check-links-and-hooks).
Record approval in the current chat for interrupted recovery. Save the approved
copy in a local JSON file outside the repository with `source` and `destination`
for the canonical paths, `source_revision` and `revision` for their full SHAs, and
a `links` object. Its keys are the full recorded host link paths involved in
the move, including paths already served by a split destination. Each value is the current raw target
from `readlink`, or `null` when the link is absent. Keep the approved file intact.
After approval
and immediately before invoking take-over, inspect the inventory again. Compare
the source checkouts, recorded host skills, interrupted-update findings, live
links, and hooks with the approved inventory. Recheck the canonical path, inspected full HEAD SHA, and
cleanliness of every source checkout that supplies affected links, the
destination, and the invoking installer. Keep other Git commands out of the
prepared destination during the move. If anything changed, preserve records and
links and get approval after inspecting the new state.

From the selected installer, run
`bin/install --take-over --directory DIR --approval-file FILE --repository URL --branch BRANCH`.
Use `--release VERSION` in place of `--branch BRANCH` for a release.
The approved source path also identifies the old installation if its `shaka`
link is missing. Add `--recover-pending` only for the approved
pending recovery below.

### Preserve owners when tower rules may change

Before changing the revision tower links load, compare both revisions' MCT and RCT instructions.
Apply these checks if the rules may differ or compatibility is uncertain.

For first-time setup, verify that the affected installation records and live
links select neither Codex tower skill. Check the affected hosts' native chat
listings and relevant histories for established or pending registrations.
If those reads establish an empty owner set, switch to the inspected revision
before enabling the tower flags. An empty owner set needs no master pause or
post-switch owner acknowledgment. If registration history is incomplete or
shows a tower, keep setup paused and reconcile it before switching.

1. Have the maintainer direct the existing master to pause registrations in its
   own chat. Use **Pause registrations for an installation change** in `$mct`.
   Give those instructions directly to a master using older rules. Wait for its
   pause acknowledgment. Before asking for the owner snapshot, check the native
   activity and transcripts of affected Codex chats for running or queued tower
   setup turns. Let exact existing reservations finish. Have the maintainer stop
   other outgoing setup turns and verify they cannot resume under the old rules
   during the move. Older RCTs can change their own title and pin before contacting
   the master, so a master pause alone cannot stop them. Confirm the title and pin
   state for affected candidates. If an old turn could still write or an unexpected
   sidebar change is unresolved, leave the installation in place.
   If the revision already changed, use the verified owner set from before it.
   Otherwise have the master reconcile owners under the source rules. Use
   [legacy ownership verification](#verify-legacy-ownership) for older records
   and **Coordinate through existing owners** in `$mct` for current records.
   Record the verified repository IDs and owner chats across hosts.
   If any owner or prior evidence is missing, keep setup paused and ask the
   maintainer to restore a verifiable installation.
2. After verifying the new installation and any release settings, reload
   `$mct` in the existing master. Verify receipts, completion, and sidebar state
   for the same owners recorded before the move. If an acknowledgment, owner,
   or the full owner set cannot be verified, report it and keep setup paused.
   Resume only after the master confirms the same owners and the maintainer
   directs it to resume.

### Verify legacy ownership

Verify the original master and owner's native acknowledgment and the owner's
title and pin. Tie that registration to the current verified GitHub ID with
trusted historical evidence or explicit maintainer confirmation of the same
acknowledged owner. Record the confirmation in the master chat for both sides
of the switch. A name or current origin alone is insufficient. If acknowledgment
or ID evidence cannot be verified, keep setup paused.

### Check project settings for a release switch

Before moving any links, confirm the incoming helper passes the
[project settings checks](migration.md#project-settings-check-criteria)
for every project affected by the links or hooks that move. Confirm the project
list with the maintainer if the workspace cannot establish it. Keep the active
installation if the list is uncertain or a check fails.

## Recover a Codex tower installation

Pause setup and [stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers).
Read `install --status`. If the helper cannot run, use `ruby DIR/bin/install --status`
with trusted Ruby 3.4 or later. Get approval for each recovery action and recheck status
afterward. Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change)
around any revision change. If the checks are unavailable, keep setup paused
and ask the maintainer how to restore a verifiable installation.

Check all status findings for an interrupted update (B7) before any repair,
including missing Ruby. Preserve staging and its marker.
If a pending SHA exists, report it with the recorded SHA and current HEAD. When
HEAD is one of those two SHAs and source ownership can be verified, offer to
complete the pending revision by taking over into a separate clean checkout at
that exact pending SHA, from the recorded origin and branch or release. With
approval, set the destination SHA in the approval file to the pending SHA and
use the recovery take-over below with `--recover-pending`. Keep the old checkout,
retired record, and staging evidence. If the maintainer wants a different target
or the source cannot be verified, report the blocker and leave setup paused.

For staging without a pending SHA, use a recovery take-over at the original
recorded SHA without `--recover-pending`. Verify the active checkout and establish its
ownership from the record and remaining links. A missing link can be restored
with the move if its recorded target is verified and no other owner claims it.
Confirm at the final approval check that no pending SHA appeared. Preserve the
old checkout, retired record, and staging evidence.

For missing Ruby (B8) without B7, run read-only status with trusted Ruby 3.4 or later.
On a clean dedicated checkout at its recorded SHA, use that Ruby and approval
to run `bin/install`. For a development checkout, use take-over below.
Use [switching tower versions](#switch-codex-tower-versions) for any revision change.

For a missing link (B9) without B7, verify the dedicated, clean checkout is at
its recorded SHA and that the step status names restores the link from that
checkout. With approval run that step, check status, and verify the installation.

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

For E1 or a development checkout (C3), verify the source's
cleanliness, recorded SHA, and links when `install --verify` cannot run. Follow the
destination preparation, approval, and verification above. Run the verified
installer with trusted Ruby 3.4 or later if the recorded Ruby is missing (B8).

For an install inside a linked worktree (C3), leave migration to the maintainer.
Apply the ownership checks around any revision change.

For a wrong branch or detached HEAD (B4), preserve the current commit in a
separate checkout if no ref holds it. Inspect the branch and commit in the
installation record. Use the ownership checks before and after any approved
revision change. If the source owner or recorded commit cannot be verified,
leave HEAD in place and report what is missing.

For a checkout behind its record (B11), verify that the proposed fast-forward
targets the full recorded SHA. Apply the [ownership checks](#preserve-owners-when-tower-rules-may-change)
around the in-place revision change. Leave HEAD in place if a source owner
cannot be verified. After the approved fast-forward, check status and verify
the installation before the post-move ownership check and setup resumption.

For local commits (B2) or a manual pull (B1), inspect both revisions and keep
the current HEAD in a separate development checkout. With compatible tower
rules, a clean checkout, and approval, run `git reset --keep RECORDED_SHA` in
the registered checkout and verify it. If rules may differ, keep setup paused
and ask the maintainer how to restore a verified installation.
