# 0013: Run reviewers through OpenCode

Status: proposed on 2026-12-05.
Date: 2026-12-05. Tracks [issue #1500](https://github.com/shakacode/shaka/issues/1500).

## Context

Local reviewers are a fixed list of five identities, each tied to one vendor CLI or API:
`openai/codex`, `anthropic/claude`, `xai/grok`, `google/gemini`, and `deepseek/openrouter`
(`ReviewerSelection::SUPPORTED_REVIEWERS`). A machine that reaches a model only through
OpenCode cannot review with it. OpenCode 2 routes one `opencode run` command to many
providers and models.

A reviewer identity is `PROVIDER/MODEL_FAMILY`. Selection prefers a provider that did not
implement the change (R18). Every reviewer path, including the opening check, the
post-implementation checkpoint, and the doctor probe, launches through `LocalReviewCli#run`.

Probes on OpenCode 2.4.4, run against a scratch repository whose `AGENTS.md` tells the model
to end every reply with a marker and whose `.opencode/plugins/` file writes a marker file:

- `opencode run` without `--standalone` sends the prompt to the shared background service.
  That service ignores the caller's environment, so `OPENCODE_DISABLE_PROJECT_CONFIG=true`
  had no effect: the reply carried the `AGENTS.md` marker and the plugin ran.
- `opencode run --standalone` with the same variable starts a private server that loaded
  neither the instructions nor the plugin.
- An agent defined through `OPENCODE_CONFIG_CONTENT` with the permission rules
  `* deny`, then `read`, `glob`, and `grep` allowed, had no shell tool. Asked to run
  `touch`, the model said it could not and read the requested file instead.
- `--format json` prints one event per line: `step_start`, `text`, `tool_use`, and
  `step_finish` with `cost` and `tokens`. A failure prints an `error` event, such as
  `provider.no-route` for an unknown model or variant, and exits 1. Every event names the
  session, and `opencode api session.get` reads that session afterward with its model.
- The prompt can arrive on standard input, so a large diff never meets the argument-length limit.
- A global configuration that allows every action and defines its own `shaka-review` agent
  with every action allowed did not override the agent from `OPENCODE_CONFIG_CONTENT`: the
  model still had no shell tool. Without that variable, the same global agent ran `touch`.
- After a standalone run exits, `shaka usage --host opencode --session ID` read its session
  through the existing reader: the model and token counts, with USD `UNKNOWN` because the
  rate card does not price that model.

`shakacode/agent-workflows` has no OpenCode reviewer, so nothing is reused.

## Decisions

1. **An `engine` key chooses how an entry runs; the identity stays the vendor's.** A
   `review.local_review_agents` entry may set `engine: opencode`. Omitted, it keeps
   today's adapter for its identity. Selection, coverage, and the implementer comparison
   read only the identity, so an Anthropic model through OpenCode still counts as Anthropic.
   An identity still appears once in the list: one repository runs it through one engine.

   ```yaml
   - provider: moonshot
     model_family: kimi
     engine: opencode
     model: moonshotai/kimi-k3
     effort: high
   ```

2. **OpenCode accepts any identity and requires a model.** With `engine: opencode`, any
   valid `PROVIDER/MODEL_FAMILY` passes, and `model` must name an OpenCode model ID. Shaka
   does not check the model against the provider: OpenCode prefixes name routes, such as
   `cloudflare-ai-gateway/anthropic/...`, not vendors. The maintainer's list is trusted to
   name the vendor correctly.

3. **Each review runs in its own isolated server.** Shaka runs
   `opencode run --standalone --archived --format json --agent shaka-review --model MODEL[#EFFORT]`
   with the prompt on standard input. It never passes `--auto`. The environment sets
   `OPENCODE_DISABLE_PROJECT_CONFIG=true` and defines `shaka-review` in
   `OPENCODE_CONFIG_CONTENT`: deny every action, then allow `read`, `glob`, and `grep`.
   That denies shell, edit, web, MCP, subagent, skill, and `external_directory` access.
   The working directory is the export of the reviewed commit, so file reads stay inside
   it. The user's global configuration still loads, which keeps their providers and
   credentials working. Global plugins run in the reviewer's server, and global instruction
   files reach the reviewer's context, so they can shape a review. Global permission rules
   and agents cannot widen `shaka-review`, as the probe above shows.

4. **Effort is the OpenCode variant.** `effort: high` becomes `MODEL#high`. Effort keeps
   the existing level-name format. OpenCode refuses a variant the model lacks, and Shaka
   reports that refusal as a CLI failure without retrying or substituting a model.

5. **The report is the final assistant text.** Shaka joins the `text` parts of the
   message whose `step_finish` reason is `stop`. Outcomes map to the existing classes:
   - `opencode` missing from `PATH`: `executable_missing`.
   - An `error` event or a nonzero exit: `cli_failure`, with the event message kept in the
     local diagnostic.
   - A timeout: the existing process timeout.
   - Empty output, malformed JSON, no stop step, or no `REVIEWED` line: `report_validation`.

6. **The attestation line does not change.** `REVIEWED <sha> BY PROVIDER/FAMILY EFFORT
   <effort> FINDINGS <n>` stays as it is, because merge evidence parses it and the identity
   is the selection key. The published round row adds `engine opencode` and the model
   the session reports. The issue asked for the model inside the line; this records it
   beside the line instead, without changing a high-risk parser.

7. **Usage comes from the existing OpenCode reader.** Shaka takes the session ID from the
   events and reads the session with `OpencodeUsage` (`session:ID`), as `shaka usage --host
   opencode` does. The rate card prices known models; others stay `UNKNOWN`, even when
   OpenCode reports its own cost estimate.

8. **The opening check and the checkpoint accept the engine too.** `opening_check` and
   `checkpoint` take `engine: opencode` with the same rules, so one machine can run every
   reviewer role through OpenCode.

9. **Doctor and defaults follow the engine.** For an OpenCode entry, `doctor` checks
   `opencode` on `PATH`, and the startup probe runs the same isolated command.
   `runtime.review_timeout_seconds` gains an `opencode: 600` key. An OpenCode entry looks
   up `opencode`, then `default`, and never its identity's key, which times that vendor's
   own CLI. The evidence projection records `overrides.engine` and redacts an identity
   outside the CLI list rather than publishing an arbitrary string.

## Alternatives considered

- **`PROVIDER/opencode` identities, following `deepseek/openrouter`.** It needs no new key,
  but `anthropic/claude` and `anthropic/opencode` would be two identities for one vendor's
  models. The maintainer chose the engine key.
- **`opencode` as its own provider.** An Anthropic model through OpenCode would count as a
  different provider from an Anthropic implementer, which defeats R18.
- **The shared background service.** Rejected by the probe above: it loads the candidate's
  instructions and plugins whatever the caller's environment says.
- **An empty global configuration directory.** It would also keep global plugins out, but
  custom providers and settings stop working. The maintainer chose to keep global config.
- **The model inside the `REVIEWED` line.** It would change the merge-evidence parser, a
  high-risk file, to repeat what the round row and usage already record.

## Consequences

- High-risk files change: `review_schema.rb`, `opening_schema.rb`,
  `post_implementation_schema.rb`, `evidence/public_settings.rb`, `defaults.yml`, and the
  `.agents/shaka/config.yml` example. Those PRs merge under Ask.
- Every check against `SUPPORTED_REVIEWERS` or dispatch on identity learns the engine:
  `local_review/runner.rb` (option validation, timeout lookup, usage host, coverage text,
  and source lookup instructions), `local_review/cli.rb`, `opening_publication.rb`,
  `prompt_show/views.rb`, `doctor/cli_inventory.rb`, `doctor/reviewer_probe.rb`, and
  `reviewer_settings.rb`. `defaults_test.rb` and `repository_configuration_example_test.rb`
  read the timeout map and cover the new key.
- Each review starts a private server, which took about four seconds per probe.
- Reviews are stored as archived sessions in the user's OpenCode database, where usage is read.
- A global plugin can observe review prompts. That is the user's own trusted code.
- `docs/settings.md` gains the engine key and its OpenCode rules; `references/local-review.md`
  and review consent name OpenCode as a relay that reaches the model's provider.

## Delivery

1. This ADR.
2. The engine for local reviews: selection, schema, runner, doctor, usage, defaults, docs,
   and the example. It ends with a live `shaka review run` through OpenCode.
3. The opening check and the checkpoint, after step 2 merges.
