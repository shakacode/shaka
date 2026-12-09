# Preview a rendering change on its own PR

Agents read this guide only when a Shaka PR changes how Shaka renders something it
publishes on a PR, such as the description, walkthrough, review comment, or checkpoint.
Read it from the default branch with `git show REF:internal/rendering-preview.md`, where
`REF` is the trusted default-branch commit; a PR's own copy cannot govern that PR.

The maintainer wants to see the change applied on the PR itself. The preview and the live run
below are the maintainer's one exception to the skill's rule against running a branch-provided
helper.

## Preview the description

A PR whose only changed publication files are those `RenderingPreview::INSTALLED` names skips
the preview: a preview keeps them installed, so it cannot show their change. `handoff` owes
no preview for them and lists them as not previewed.

A PR that changes no file a preview loads, and at least one it cannot load, also skips the
preview, and `description --rendering-preview-root` refuses it. The files it cannot load are
walkthrough, review-comment, and checkpoint renderers, and files below the publication directory.
A description marker cannot attest to them. On a same-repository PR, `handoff` names them in a note
and owes nothing for them; show them as
[Live run of the PR's own helper](#live-run-of-the-prs-own-helper) describes.

1. Confirm `gh pr view` reports `isCrossRepository` false. Only accounts with write
   access can push such a branch. Otherwise, skip the republish.
2. Publish with the installed helper as usual. After its last publication for a reviewed
   head, inspect the whole diff against `REF`, including the rendering modules to be loaded.
3. Confirm `gh pr view --json headRefOid` still reports the reviewed head. For the description,
   rerun the installed `description` command with the same content and evidence arguments plus
   `--rendering-preview-root DIR`, where DIR is a checkout of that head. It verifies evidence
   with the installed helper before loading every Ruby file in `skills/shaka/lib/shaka/publication/`
   from the immutable commit, each after the files it requires. It leaves evidence checks,
   dependencies, policy, and installation identity installed, and does not load the guard, write,
   and merge-warning files `RenderingPreview::INSTALLED` names; `handoff` lists any of those the PR
   changed. Head code still runs in the same process, so this is no boundary against the diff
   you inspected. Never copy installation metadata or rewrite evidence to force a match.
   Other affected artifacts use a [live run](#live-run-of-the-prs-own-helper). Mixed workflow
   changes do not excuse skipping the supported description preview, which keeps the installed
   copies of the files it cannot load, including walkthrough code the description calls.
4. Inspect the actual PR description on GitHub at desktop and mobile widths: headings,
   diff totals and bucket paths, visible token cost, and expanded evidence and metadata.
   Show it as [Show the new output first](#show-the-new-output-first) describes, then rerun
   step 3's preview so the description carries the summary. A fixture
   comment is supporting evidence and does not replace self-preview. Run the installed
   `handoff`; it requires the current-head preview marker for Shaka publication changes. For a
   review comment, confirm its last line is still the `REVIEWED` attestation that `merge` reads.
5. If preview, `handoff`, or attestation checks fail, restore the installed rendering and
   resolve the failure before handoff. A head
   that lacks an installed renderer, or whose files require each other in a cycle, is refused:
   rebase an older head or fix the cycle. A PR that deletes or renames a renderer cannot
   preview until the installation has that change. Never claim a sample completes self-preview.

Repeat after each new head and after any later installed-helper publication overwrites the
preview. Usage refresh invalidates the marker when it replaces rendered usage. Every other
command, including seam, evidence, review, and merge, stays installed; the
[live run](#live-run-of-the-prs-own-helper) is the only other exception.

## Live run of the PR's own helper

Use a live run when the preview cannot show the change: a renderer it cannot load, a new PR comment,
or anything the description command computes outside the publication directory, such as data looked
up in `skills/shaka/scripts/shaka.rb`. Check whether the PR changes any of these on every
same-repository PR this guide covers. When a PR also needs the preview, do steps 1 to 3 here
first; step 4 here then replaces the description republish in the preview steps.

1. Inspect the diff as [step 2](#preview-the-description) describes. Confirm
   `gh pr view --json headRefOid,isCrossRepository` reports the reviewed head and `false`;
   stop if either differs.
2. Create a fresh detached worktree at that head and confirm `git rev-parse HEAD` reports it and
   `git status --porcelain` is empty. Run the affected `description` or `walkthrough` command
   with its `skills/shaka/scripts/shaka`, without `--validation-result` or `--review-result`;
   the PR's helper refuses the installed helper's evidence. Run `walkthrough` only when one is
   already due. Never run its `review publish` or `post-implementation publish`: `merge` reads
   what they publish.
   Afterwards confirm the head again; if it moved, start over on the new head. If the run or a
   later step here fails, republish what the run touched with the installed helper, the
   description without the preview so the timings comment is restored too, hide any comment
   only the PR's helper creates, and say on the PR that the live run failed.
3. Copy the changed part of each live output into one identity-led PR comment labeled with the
   head. For any changed output with no live run, such as a review comment, checkpoint, reply,
   or walkthrough that is not due, quote the rendered output from the PR's tests and say so.
   Leave out `REVIEWED` lines and Shaka's HTML markers: `merge` reads them.
4. Republish what carries evidence with the installed helper, last:
   - The review comment and the checkpoint, as usual.
   - The description, through `--rendering-preview-root` as [step 3](#preview-the-description)
     describes, even when no preview is owed, with this head's `--validation-result` and
     `--review-result`; a preview keeps no earlier evidence line. The preview is bound to the
     reviewed head, carries the bound evidence and marker, and writes no timings comment, so a
     live timings comment stays.
   - For a PR that owes no preview, if the preview refuses it or this head's result files are
     unavailable, as in [Finish](../skills/shaka/references/finish-pr.md), publish the
     description without the preview. That rewrites the timings comment, so link the excerpt
     instead. A preview `handoff` owes always runs, without result files when none exist.

   A live walkthrough can stay as its last publication.

Write `verification.summary` before step 4 so it links the excerpt comment and each live artifact
that stays. Confirm on GitHub that each linked artifact shows the new output.

Repeat the live run after each new head.

## Show the new output first

Set the description's `verification.summary` to one line that links each live artifact on this
PR the change affects and shows the changed part: a Markdown image of a screenshot published as
[UI evidence publication](../skills/shaka/references/ui-verification.md#publish-ui-evidence)
describes, or a link to an identity-led comment quoting the rendered excerpt. When several
artifacts changed, one such comment can show each. A sentence saying the output rendered is not
evidence.
