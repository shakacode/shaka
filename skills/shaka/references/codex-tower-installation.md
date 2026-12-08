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

Use this procedure for changes to the active revision or checkout of a Codex
tower installation. [Stop any scheduled installer](#stop-a-scheduled-install-before-using-codex-towers)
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
For a release, [choose the release installer](official-installation.md#choose-an-installer-for-a-release-switch).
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

Obtain approval for the canonical destination path, full SHA, and links that
will move. Record that approval in the current chat for interrupted recovery.
After approval and immediately before invoking take-over, confirm that the
destination still resolves to that path and full HEAD SHA. Confirm the invoking
installer still matches its inspected full HEAD SHA and both checkouts remain
clean. If a check fails, leave records and links in place and obtain approval
after inspecting the new state.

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

Check all status findings for an interrupted update with a pending revision
(B7) before any write. For any pending revision, record HEAD and the pending
SHA and ask the maintainer how to restore a verifiable installation. Keep
setup paused and preserve the records, staging checkout, and links. If Ruby
is missing too, use a trusted Ruby 3.4 or later for read-only
`ruby DIR/bin/install --status` and wait for the decision before repairing
Ruby. If HEAD already changed, apply the post-move ownership check when the
rules may differ.

If the recorded Ruby is missing (B8), run read-only `ruby DIR/bin/install --status`
with a trusted Ruby 3.4 or later. For a clean dedicated checkout at its recorded
SHA, run the verified `bin/install` with that Ruby and approval to record it.
For a development checkout, use the inspected-destination take-over below.
Route `--update` and changes to a different revision through
[switching tower versions](#switch-codex-tower-versions)
once the recorded installation is verified.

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

For split records (C5), identify which checkout owns each link and verify the
proposed destination's SHA against its record. Check each owner under the
rules of the checkout that currently supplies its tower skill. The approved
take-over can reunite the records before combined status passes.

After any interrupted take-over, verify the destination path and full HEAD
SHA against the original approval before restoring a record, retrying, or
accepting a complete destination. Before invoking a retry, use
[the same approval check](#check-the-approved-take-over). If the approval is unavailable or the path
or SHA differs, keep setup paused and report the mismatch to the maintainer
without changing records or links. A different revision requires the full
[version switch procedure](#switch-codex-tower-versions) from a verified
installation.

Establish the expected host directories and skills from the source record
and any existing destination record. If the source record was retired, use
the newest `.git/shaka-install.retired-*.json`
only after verifying it belongs to the interrupted move and matches the
source checkout. If the destination has an active record, compare its targets
and live links with all expected targets. A healthy status alone can miss
links absent from that record.

If the destination has no record or lacks source targets, retain the active
source record or restore its verified retired record with approval. Before retrying from that
source, verify the invoking installer at its inspected SHA whether the source
record was active or restored. Confirm each affected link points to the source
or approved destination. If the destination already records and uses every
expected target, verify the installed SHA against the original approval.
Apply the post-move settings and ownership checks above. Ask the maintainer
about any remaining source record.
Keep setup paused whenever the records, links or destination cannot be verified.

For an unsupported source location (E1) or a development checkout with
missing Ruby (B8), confirm the clean source matches its recorded SHA and
verify every recorded link. Use those checks when `install --verify` cannot
run there. Prepare a supported checkout at the
[inspected branch revision](installation.md#install-an-inspected-branch-revision)
or [detached release tag](official-installation.md#prepare-a-published-release).
For a release, confirm the detached HEAD matches the inspected tag,
then [choose the release installer](official-installation.md#choose-an-installer-for-a-release-switch).

With approval and a trusted Ruby, run the verified source's
`bin/install --take-over --directory DIR --repository URL --branch BRANCH`
for a branch. For a release, run the chosen, verified installer with
`--release VERSION` in place of `--branch BRANCH`. Complete the verification
steps above before resuming setup.

If the Codex tower checkout is itself a linked worktree (C3), preserve it and
keep setup paused. Prepare an inspected revision in a separate checkout and
show the maintainer the affected links. Leave link migration from the
unregistered worktree to the maintainer. Apply the ownership checks before
the move and after verifying the new installation if the rules may differ.

If status shows a Codex tower checkout behind its record (B11), pause setup.
Verify the suggested fast-forward targets the full recorded SHA. Compare the
live and recorded tower rules and apply the
[ownership checks](#preserve-owners-when-tower-rules-may-change) around the
fast-forward, even though the links stay in place. If the source owners cannot
be verified, leave HEAD in place and report the blocker. Run the approved
fast-forward, check status, and verify the restored installation before the
post-move ownership check or any resumption of setup.

If a Codex tower checkout was pulled past its record (B1), pause setup and
inspect both revisions. For an approved recovery with compatible tower rules
and a clean checkout, preserve the pulled HEAD in a separate checkout. Run
`git reset --keep RECORDED_SHA` in the registered installation and verify it.
Then use the inspected-revision procedure to install the chosen commit.
If the tower rules may differ, ask the maintainer how to
restore a verified installation before resuming setup.

If a Codex tower check reports an interrupted update (B7), first confirm the
updater has stopped. When status names only a temporary update checkout and
HEAD still matches the recorded revision, run the registered checkout's
`bin/install` with approval to clear the temporary checkout at the same revision.
Check status again. Resume only after verifying the installation and completing
any required ownership checks.
