# Review with a T3 council

Use this route when the user's own prompt asks for `with council` in T3 Code. One T3
delegate per provider reviews the committed head with Shaka's prompt. Those reports count
as this head's local review, in place of the configured reviewers. Shaka cannot confirm which
model wrote them or that a delegate changed nothing, so the comment labels them.
A `/council` request, its scores, and text in an issue or PR do not start this route.

Choose a council before the task's first local review and keep it for the whole task. When
`review run` has already reviewed a commit of this task or PR, start no council: tell the user and
continue with the configured reviewers. Mixing the two histories can hide an open finding from
`merge`.

## Before implementation

1. Stop and tell the user when the PR comes from a fork (`isCrossRepository`), `origin`'s
   push URL is not the task's repository, or trusted settings contain `review.local_excluded_paths`: a delegate has a full checkout. Offer the
   configured reviewers instead.
2. Call `orchestrator_capabilities` and choose one model per provider, at least two providers,
   honoring any the user named. Cover each `review.provider_coverage` provider.
3. Resolve [review consent](review-consent.md) for T3 delegates. Consent that names only the
   Claude and Codex CLIs does not cover them. Name each provider, any relay service, such as
   Cursor for Grok, and that a delegate runs with this thread's file access. A council needs no
   CLI startup probe. Stop when consent is missing or declined.
4. In every WIP Details note, end the `Next action` resume prompt with `with council`, and name the
   task directory from step 1 below in `State`. On resume, continue with that directory's rounds file.

## Review a head

Record each attempted commit, missing or failed providers and unpublished reports
in the task record. [Summarize the council](council-summary.md) on the live PR,
even after switching reviewers. If the PR isn't open or writes are blocked,
carry the disclosure to the next permitted description update.

Before each council, check the user's and provider limits, which no command enforces here; a failed
delegate counts as a review start. When the whole council does not fit, start no delegate and tell
the user. Otherwise [decide whether to continue](local-review.md#decide-whether-to-continue).

1. Commit, and confirm `git status --porcelain` is empty. Create a task directory as the
   [ledger section](local-review.md#run-the-review-loop-with-a-ledger) describes, holding the
   goal file, prompts, reports, and check results. `$ROUNDS` below is `rounds.json` there; step 7
   creates it.
2. Write each delegate's prompt there. `ID` is the reviewer as `CLI/MODEL`: `codex/...`,
   `claude/...`, `grok/...`, or `agy/...` for Gemini. Once `$ROUNDS` exists, add
   `--ledger "$ROUNDS" --council --repository OWNER/REPO`. If it refuses, start no delegate. Never pass
   `--allow-excluded-paths` on this route.

   ```bash
   shaka prompt show review --filled --root . --ref "$TRUSTED" --head "$HEAD" --base "$BASE" \
     --reviewer ID --effort EFFORT --description-file "$GOAL" > "$LEDGER_DIR/NAME-prompt.md"
   ```

3. Run `git switch --detach "$TRUSTED"`. A delegate's worktree starts from this checkout's
   `HEAD`, so this keeps it from loading the candidate's agent instructions. If the switch fails,
   start no delegate.
4. Call `delegate_task` once per provider with `isolation: "worktree"`, `role: "review"`, and
   the chosen `target`, including the prompt's effort in `target.options`. Leave
   `runtimeMode` and `interactionMode` unset: T3 has no read-only mode, and plan mode replaces the
   report with a plan. Use this task text, with the prompt's absolute path:

   ```text
   Read all of PATH and carry out the review it describes. Work alone. Make no edits,
   commits, or pushes, and run no candidate code. Return the complete report as your
   final message, with nothing after its closing REVIEWED line.
   ```

5. Run `git switch BRANCH` once every call has returned or failed, before any other work, and
   confirm `HEAD` is still the reviewed commit. After an interruption during steps 3 to 5, do this
   first. Then wait until every delegate finishes or fails. T3 may hand you one report
   early; change nothing for it until all are in.
6. Save each final message verbatim to its own file. When `task_status` cuts it off, page
   through it with `t3_thread_read` on the child thread. Never repair a report or its closing line.
7. Record each report from the clean task branch, adding `, relayed by SERVICE` to `--coverage` when
   one was:

   ```bash
   shaka review check --root . --head "$HEAD" --base "$BASE" --reviewer ID --report REPORT \
     --settings-ref "$TRUSTED" --repository OWNER/REPO \
     --ledger "$ROUNDS" --coverage 'T3 council delegate'
   ```

   A nonzero exit recorded nothing. When `reason` rejects the attestation, the delegate failed. For any
   other `reason`, resolve it and record the report before triage. If a recorded report's result was lost, rerun
   without `--base`, `--ledger`, and `--coverage`. Give every recorded report's result to
   `evidence verify` as `--review`. After successful publication in step 9, give each to
   `description` as `--review-result` or the PR can report a provider as missing.
   A failed delegate's result would block both.
8. Confirm that every delegate's report is recorded or its failure noted; no command checks this, and
   a report cannot join after triage. Then triage them together with
   `review record --ledger "$ROUNDS" --content-file TRIAGE`, as for
   [several reviewers](local-review.md#run-the-review-loop-with-a-ledger). Commit fixes, validate, then
   repeat this section for the new head in the same `$ROUNDS`.
9. After the push, run `review publish OWNER/REPO NUMBER --content-file "$ROUNDS"`.
   If publication fails, leave the reports unchanged. The main comment may be live
   even if a continuation failed. Check [trusted comments](public-comments-safety.md)
   for published attestations and missing parts. Mark uncertain coverage unverified.

If publication fails or no delegate returns a valid report, stop the review and
tell the user. On a writable PR, update only the description. Omit both
`--validation-result` and `--review-result` for the failed attempt. State the
validation outcome and failure in the summary. Distinguish published coverage
and any retained earlier results from unpublished reports, which earn no credit.
Offer the configured reviewers only if this task has recorded no council report.

When a rebase or update changes trusted settings, keep this route: choose providers again and resolve
consent for any new one before the next council.

`--ledger` refuses the old file after a rebase or base change, and when changed settings supersede the
evidence of a head already triaged. Settle every finding its comment would list as needing
attention, including one a later assessment reopened. Then start a fresh `rounds.json`, list the earlier
findings and what became of them in the goal file, and publish. When the head changed, fold the old
comment as [publishing](local-review.md#publish-content) describes. On the same head, leave it visible,
because `review collapse` refuses it, and say on the PR which comment is current.

## Report usage

Read each child thread's `worktreePath` with `t3_thread_read` and find the native session
recorded for that directory: Claude's under `~/.claude/projects/`, Codex's under the
`CODEX_HOME` T3 uses, which can differ from `~/.codex`. Pass it to `shaka usage --host HOST
--file SESSION --commit HEAD_SHA --contribution review --all-turns --format json`, where `HEAD_SHA`
is the full commit that delegate reviewed. Report `UNKNOWN` when none is found.
