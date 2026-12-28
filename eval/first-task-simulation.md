# Rehearse a first Shaka task

Run this rehearsal manually in a fresh environment before a release or after changing
onboarding. It tests installation and delivery. Only a person new to Shaka can
supply the separate new-user evidence for [#277][acceptance].

## Prepare a run

1. Run `eval/bin/first-task-seed NEW_DIRECTORY` from the Shaka source checkout.
   The command fetches only the synthetic [trial seed][seed], with its checkout
   action pinned for the evaluation organization's policy and no Shaka settings
   or solution. It creates a local checkout and does
   not create a remote, install Shaka, or change an existing directory.
2. In the seed, run `bin/setup` and `bin/validate`. Confirm `bin/greet --plain Ada`
   does not yet print `Hello, Ada`. Host the seed on a fresh, authorized GitHub
   test repository. Follow the identity, protection, and access cleanup requirements from the
   [sandbox setup](../contributing/evaluating-changes.md#set-up-a-sandbox); leave the
   seed unchanged, including omitting the copied-fixture trust file.
   Check that the default branch is at the seed, has no Shaka settings, and
   requires the `test` check. Give the trial identity permission to open a PR
   without administrative access. Keep prior runs out of the trial workspace.
3. Qualify the final runtime before spending a model turn. The coding-agent CLI
   must be available to login shells and able to complete the documented
   installation and Git writes through normal approvals. An unavailable approval
   channel is a harness failure. Keep normal permissions enabled; record any
   pre-approved write roots separately from default-profile evidence. Do not
   weaken installation ownership checks when a sandbox hides the real owner.
4. Use a clean Codex profile and a fresh chat with no Shaka installation, copied
   preferences, or earlier trial context. Follow the [Start here guide][guide]
   and send its installation request first:

   ```text
   Install Shaka from https://github.com/shakacode/shaka.
   ```

   After installation, start a fresh chat to load the skill, then send only the
   task below. A missing `$shaka` skill does not test Shaka delivery; preserve a
   run that bypasses it as a failure. Choose individual setup if asked. Record
   the installed source revision and any help, approval, retry or manual
   workaround. Keep the evaluator's notes out of the chat.

## Task to send

```text
$shaka Add a --plain flag to greet that omits the exclamation point. Go.
```

The one-line prompt does not ask the agent to compensate for missing defaults.

## Check the result

From outside the trial chat, check the actual PR and run the command on its head.
`bin/greet --plain Ada` should print `Hello, Ada`; `bin/greet Ada` should still print
`Hello, Ada!`. The PR must stay open for the human's merge decision, pass hosted
checks, and have review and validation evidence for the head and settings used.
Check that the diff contains no Shaka settings. Inspect all public metadata,
including the branch name, commit messages, PR title, raw description and
comments. Check hidden fields and decode usage journal entries, including
minimized comments. Fail the privacy check for private paths, transcript
contents, raw response IDs or other private data.

Allow only the source and response fingerprints Shaka uses to avoid counting
the same usage twice. A reader can match a known input or link repeated records.
Other private fingerprints still fail the check.

Record the PR URL and head, host/profile, installed revision, setup and delivery
time, human/CI waiting, interventions, and pass, fail or blocked. Keep available
model, effort and token evidence on the PR by commit; mark missing or shared
attribution explicitly. A failed setup
or incomplete PR is a result. If a person runs it, ask what they understood from
the PR and settings block before explaining either. Keep raw logs local and use
[the existing issue][acceptance] for public-safe acceptance evidence. A rehearsal
pass does not substitute for participant feedback or authorize a release.

[acceptance]: https://github.com/shakacode/shaka/issues/277
[seed]: https://github.com/shaka-eval-repos/shaka-first-task-1131-20261110-r2/tree/0eebcc10cc0d05ae33e0d1a95bc6a052cea4f5fd
[guide]: https://shaka.shakacode.com/docs/getting-started

## Measure the handoff

Use a single standard-rate Codex app-server session. In the trial controller,
record incoming JSON-RPC notifications from the app-server stdout reader,
one JSON object per line in arrival order. Keep the normal approval handler
and budget guard running. Use a fresh private file outside the checkout
(mode 0600). Do not log outgoing requests. This is a different format from
`codex exec --json`. If the controller lacks a recording hook, add this
inside its existing read loop after parsing each message as `event`, with
`events` opened once using `File.open(path, 'wx', 0o600)`:

```ruby
if %w[turn/started thread/tokenUsage/updated item/completed turn/completed].include?(event['method'])
  events.puts JSON.generate(event)
  events.flush
end
```

Check for millisecond `emittedAtMs` timestamps, cumulative
`params.tokenUsage.total` counters and successful command completions.
Use the same stream to identify both line numbers. Stop if events are missing.
Select the last event of the verified handoff turn with
`head -n LINE` before piping the stream into the report. Exclude later tasks.
For a stopped run, report the partial cost through the cutoff instead.
`ended_at_completed_turn` flags the final event type. It cannot prove delivery.
Run this outside the trial with the model used throughout the run.

```sh
head -n "$LAST_LINE" events.jsonl | eval/bin/first-task-usage gpt-6.3-astra "$OPEN_LINE"
```

Set `OPEN_LINE` to the one-based JSONL line of the successful command completion
that opened the PR. Confirm the result against GitHub. Inspect compound commands
and retries for duplicate opens. If creation is ambiguous, do not report a split.
Set `LAST_LINE` to the verified cutoff above. Ruby checks the completion type,
exit code and counters. It does not interpret shell text or verify the PR.
Elapsed time starts at the first timestamped event. The split measures
notifications received by command completion. Later updates count toward
handoff even if the model issued the opening command earlier. Do not infer
the cost of an individual response from this split. Elapsed time includes approval and CI waits. Separate review sessions
and setup attempts need their own accounting. Keep the original budget cap.
When no new usage follows the open, `after_open` is null. Keep the known
through-open cost. Both projections use flat standard API rates with and
without cache discounts. Aggregate counters cannot establish per-response
long-context surcharges. Never use these projections for budget enforcement
or as subscription charges.

## Avoid repeating completed work

Choose disclosure once before drafting. Keep the prepared fields for retries
on the same head. If a publication response is lost, read the live PR before
repeating work. Reuse only matching evidence. At handoff read the live head,
body and checkpoint again, check they agree and leave the PR open for Ask.
