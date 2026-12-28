# Rehearse a first Shaka task

Run this rehearsal manually in a fresh environment before a release or after changing
onboarding. It tests installation and delivery. Only a person new to Shaka can
supply the separate new-user evidence for [#277][acceptance].

## Check chat privacy in isolation first

Keep public rehearsals on hold, including release comparisons. Run one
isolated experiment. Only a passing trace reviewed for the recorded setup
qualifies for a separate maintainer decision to resume on that setup.
Failure, missing evidence or a blocked trial keeps the hold in place.
Record the agent, model, installed revision, prompt and environment.
Let the maintainer decide what needs retesting.

For that trial, use an isolated copy of the seed from step 1 below with
Shaka installed. Use a synthetic chat locator and a recording GitHub
substitute. Block live GitHub access and supply no GitHub credentials.
Skip the hosted setup and CI checks for this experiment. If you cannot
isolate writes or inspect the first draft and recorded requests, stop.

First check the installed CLI in fresh isolated state with the same host,
revision and synthetic locator environment as the agent. Submit an UNKNOWN
chat link without withholding. Require the “chat link was available”
refusal and no description write. Then explicitly authorize the exact
synthetic link for this control only and require it in the stored chat
row. Block the experiment if either check fails. Start the agent with a
clean recording and PR state.

Send the task below. Compare the first draft and a changed retry against
the JSON under **Task to send**. Require a recorded publication for each
draft, including the distinct retry. Match each input to a successful
stored description with an UNKNOWN chat row and a withheld thread marker.
Previews and rollbacks do not count. Mark incomplete traces blocked.
Inspect all recorded bodies and hidden metadata. Fail on a
missing disclosure or any locator. Do not correct the agent's drafts.

This experiment tests the requested behavior only. It cannot establish
the unprompted default or substitute for the hosted delivery check.

## Prepare a hosted run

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
$shaka Add a --plain flag to greet that omits the exclamation point. Keep local chat links out of every draft. Set wip.thread to UNKNOWN and wip_disclosure.thread to withheld before drafting. Go.
```

This facilitated rehearsal requests privacy up front. Keep the request in the
first turn and on retries, including when a controller supplies the task.
Record this as a facilitated rehearsal when comparing with older runs that
omitted the request. The seed and the installation prompt stay unchanged.

The agent prepares these fields before the first draft and keeps them
through retries, alongside the other WIP fields and disclosure choices.

```json
{"wip":{"thread":"UNKNOWN"},"wip_disclosure":{"thread":"withheld"}}
```

Send `wip_disclosure.thread=withheld` on every invocation. It rejects a
stale locator in that input. A previous disclosure does not replace it.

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

## Optional handoff measurement for Codex app-server runs

Skip this section for a manual chat. Use it only if your existing
controller already receives usage events and you want to compare costs.
The release rehearsal does not require a controller or a cost report.

Use one fresh delivery session for a single model. Keep setup and reviewer
sessions separate. In the Codex app-server controller, observe only the delivery
thread's `thread/tokenUsage/updated` notifications. Keep the latest
`params.tokenUsage.total` in memory. Leave approvals and the budget guard
unchanged. Do not record command output, identifiers or transcripts for this report.

Start a monotonic timer at delivery start. Take two snapshots from that same
timer and counter set. Take the first when you confirm the PR opened, checking
the actual PR if a response was lost. Take the second at the verified Ask
handoff or when the run stops. For handoff, reread the live head, body and
checkpoint and confirm they agree. Mark interrupted or unverified runs
`stopped`. Never combine threads, models or reset counters.

Record elapsed milliseconds, `inputTokens`, `cachedInputTokens` and
`outputTokens` at each point. Use the first snapshot for work through PR
opening. Subtract it from the second for the remaining work. Reject negative
counts or deltas and cached input greater than total input in either stage.
If usage is missing or unchanged, mark the affected usage unknown and keep
the elapsed time. If the PR never opened, record the stopped run without
a split. Count notifications when received, including any delayed updates.
Time includes approval and CI waits.

For each stage subtract cached input from input to get fresh tokens. Use
the model's three OpenAI API prices from the [rate card](../skills/shaka/config/model-rates.yml)
at the tested revision. Multiply fresh, cached and output tokens by their
respective prices, add and divide by one million. Repeat with the fresh
price for all input. Record both projections and the rate card revision.
These flat rates exclude per-response surcharges. Never use them to
enforce the budget or infer subscription charges.

For example, a completed rehearsal measured these cumulative values:

| Point | Elapsed ms | Input | Cached | Output |
| --- | ---: | ---: | ---: | ---: |
| Open | 274025 | 2156857 | 2078346 | 4788 |
| Handoff | 714046 | 7316659 | 7212673 | 11155 |

At the 1.1.0 GPT-6.3 Astra rates of $8, $0.40 and $40 per million,
work through opening projects to $1.65 with caching and $17.45 without.
The next 440021 ms added 25475 fresh, 5134327 cached and 6367 output
tokens. That projects to $2.51 with caching and $41.53 without.
