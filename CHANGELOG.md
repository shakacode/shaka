# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/2.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
From 1.0.0, a change that stops an existing `.agents/shaka/config.yml` or a
command listed in [what stays compatible in 1.x](https://shaka.shakacode.com/docs/migration#what-stays-compatible-in-1x)
from working is a major version.

## [Unreleased]

### Added
- Merge QA-flagged PRs without waiting for approval: set
  [`merge.qa_timing: after_merge`](https://shaka.shakacode.com/docs/settings#mergeqa_timing)
  and Shaka labels each one `qa-required` so QA can test it after the merge. The default still
  waits. Update every Shaka installation before you add the setting.

## [1.2.0] - 2026-12-30

### Added
- Use `shaka pr OWNER/REPO NUMBER --compact` to preview checks, reviews, risk
  and next steps on an open PR, with links to the full evidence.
- The PR description counts review rounds across rebases, flags earlier open
  findings and summarizes Council feedback and missing reports.
- Pinned installs notify you when a newer stable release is available on
  GitHub. Your installed version stays pinned until you choose to upgrade.
- Follow [your first Shaka PR in T3 Code](https://shaka.shakacode.com/docs/t3-code)
  from setup through the merge decision.

### Changed
- Agents load the workflow one phase at a time. This avoids reading a partial
  copy first when the host cuts off long output.
- Codex waits longer for running commands to finish, reducing the number of
  model turns spent checking their progress.
- During non-interactive work on an existing draft PR, Shaka can push a
  validated conflict-only fix before local review finishes. The PR stays
  in draft and still needs the required reviews and checks before merging.

### Fixed
- Shaka reports malformed Git tree listings when checking trusted paths.
  A filename with invalid UTF-8 bytes no longer hides other files.
- Control towers recognize existing setup records in T3 Code 0.1.18 when
  the host omits fields that have their default values.
- `shaka install --status` recognizes official release pins instead of
  reporting them as forks.

## [1.1.1] - 2026-12-28

### Fixed
- When you request multiple local reviews by count, Shaka prefers distinct
  providers that did not write the change. Fallback reviewers only fill vacancies.
  Projects that require specific providers keep that coverage.

### Added
- Read [how Shaka 1.0 was built](https://shaka.shakacode.com/docs/articles/building-shaka)
  and [how we counted model usage](https://shaka.shakacode.com/docs/articles/shaka-usage).

## [1.1.0] - 2026-12-28

### Added
- Use a repository control tower on any of the four supported hosts without
  setting up a master tower. Add a master when you need to coordinate repositories.

- In T3 Code, ask Shaka to handle routine decisions and leave the merge to you.
  Shaka carries that choice across handoffs, even when the team uses Auto.
- Use optional Tstack guidance to draft PRs and review replies while Shaka
  publishes them. Keep one chat responsible for checks and review feedback.
- Use `/shaka takeover PR_URL` to finish a contributor’s PR in place. Shaka
  keeps their commits and credit, and your merge choice still applies. See
  [Review and merge a contributor’s PR](https://shaka.shakacode.com/docs/maintainer-pr-handoff)
  for the steps from first review to merge.
- In T3 Code, ask where a PR stands without changing it, or reassess stale
  work before a rebase.
- In T3 Code, use [`/shaka TASK with council`](https://shaka.shakacode.com/docs/t3-review-council)
  to have reviewers from several AI companies perform Shaka’s local review.
  Shaka checks and records each report against the reviewed commit.
- Beside the estimated cost, PR descriptions list the skills used, show which revisions matched local
  files at publication, and link to the review. See how many defects and risks
  were fixed or dismissed and whether any findings still need attention.
- Agents can load a complete workflow phase with `shaka workflow --phase ID`.
  Shaka instructs agents to reread every phase after a chat summary. During
  PR polish, agents can reload just the phase a host cut off.
- Give Shaka council or sol-loop findings to check against the current commit.
  Shaka reports unresolved disagreements even if a later review omits them.
- The new `--filled` option for `shaka prompt show review` includes the diff.
  Use the trusted default branch’s full commit SHA for `--ref`. Supply the
  full base and PR head SHAs with `--base` and `--head`, and name the reviewer
  with `--reviewer`. Add `--ledger` to include earlier findings.
- Usage reports include prices for Claude Opus 5.6, including fast mode,
  and Claude Sonnet 5.6.

### Changed

- In T3 Code, Shaka and both control towers use T3’s native tools first for
  PR status and checks. Shaka’s trusted reader still filters the discussion.
- Shaka runs local Claude reviews without saving them in your chat history.
- Use `/shaka polish PR_URL` to prepare an open PR without merging it.
  Existing `finish` prompts still work.
- In T3 Code, Shaka tells you when a thread is ready to settle and leaves it active.
- Lightweight commands skip installer code they do not need and load network
  and parser libraries on demand.
- Shaka counts `review run --ledger` starts, including failed launches, across
  ledgers in the same directory for a task. T3 council reviews do not count.
  After an upgrade, [account separately for missing starts](https://shaka.shakacode.com/docs/settings#reviewlocal_max_rounds),
  including reviews launched without a ledger.
  When you change direction, you can ask for a fresh count and a new limit.
  Shaka keeps the lifetime total and your reason for restarting.

### Fixed

- Shaka now recognizes an isolated decision marker under `1. Example` when you
  [follow the numbered example format](https://shaka.shakacode.com/docs/settings#require-a-shaka-checkpoint-before-merge).
  If the description has other fences or raw HTML blocks, show the example
  marker as inline code instead of putting it on a line by itself.
- PR polish and evidence checks flag malformed descriptions and explain how
  to repair them. Use `shaka doctor --base BRANCH` to check evidence coverage.
- If you use another host’s tower command in T3 Code, Shaka names the
  matching T3 command and explains how to install it.
- When a branch is missing from `origin` but a fork PR uses the same name,
  `shaka branch check` tells your agent to pause.
- A Claude review from a council or a separate chat no longer shortens
  the hosted Claude review.
- Repository control towers hand PR takeovers to a separate delivery chat.
- Shaka’s squash messages keep every co-author you list in the last paragraph.
  Before, some could be lost. Put only `Co-authored-by` lines there. Shaka now
  refuses a last paragraph that mixes them with other text.
- The Claude Code Stop hook skips fork PRs you take over.
- Shaka clears its wait labels after it merges a PR or finishes work on
  a merged PR it owns. Closing without merging keeps the labels.
- `install --status` warns when a retired Antigravity checkout still
  contains a plugin manifest that can interfere with discovery.

## [1.0.0] - 2026-12-21

Shaka 1.0 is the first stable release of the Shaka skill for AI coding agents.
Give your agent a task and get a pull request with the checks it ran, an
independent review for substantial changes, and any gaps you still need to assess.
Use [Ask or Auto](https://shaka.shakacode.com/docs/working-with-shaka#choose-a-merge-policy) to choose how
Shaka handles merging. Repository checks and approvals still apply.

The [release behavioral gate](https://github.com/shakacode/shaka/blob/main/eval/release-behavior.md)
did not run for 1.0.0; it applies again to later releases.

### Added

- Install Shaka and run `shaka review run` from a native Windows shell.
  `shaka evidence run` also works there with full Git for Windows, which
  provides `sh.exe`.
  Stopping a check on Windows is best effort, and a stopped check never counts
  as passing. See
  [manual installation](https://shaka.shakacode.com/docs/manual-installation)
  for the PowerShell steps.
- For a fresh install on Ruby 3.4 or later, run `gem install shaka --version 1.0.0`
  and `shaka-install _1.0.0_ --agent codex`. The installer links the skill to the matching
  GitHub release. Existing installations keep their registered branch or release.
  See [manual installation](https://shaka.shakacode.com/docs/manual-installation)
  for source installs and how to switch to a published release. The installer can
  link the skill for GitHub Copilot. Copilot installation has been tested, and
  a full Copilot delivery remains unverified.
- Try Shaka on a small task with individual settings kept in your local clone.
  Teams can review shared settings in a PR and try that PR's pinned settings
  before adopting them. You can also try an unmerged Shaka revision without
  changing your normal installation.
- Resume unfinished PRs from the recorded revision, checks, and next action.
  Use `install --status` and `install --repair` for installation recovery. You
  can retain the old checkout when you switch releases and restore its skill
  links if needed.
- See evidence on the PR for what changed, what passed, and what the reviewer
  found. Ask for a code walkthrough, use interactive mode to steer a draft PR,
  and use timing and token estimates to review your delivery process. Usage
  reports cover Antigravity and price GPT-6.2 and Gemini models. When the agent has
  published a UI check, the description links it as **Screenshots**. Shaka's
  own records sit under **Shaka metrics** in one 🤙 Shaka details fold, led by
  a copyable Claude or Codex chat link when one is available. Shaka asks the
  agent for squash messages that lead with the outcome, draw on the whole PR
  description, and list changes, limits, and follow-ups as bullets.
- With team settings, list your team's skills in `.agents/shaka/packs/` on the
  default branch so Shaka offers each one at the step where it helps. PRs show
  the results of those companion skills, including whether their findings were
  applied. See
  [offer your team's skills](https://shaka.shakacode.com/docs/working-with-shaka#offer-your-teams-skills-at-the-right-step).
- With `project_guidance.pr_evidence` set, add a `<!-- shaka -->` line to your
  pull request template to choose where Shaka's sections appear. See [use your pull request template](https://shaka.shakacode.com/docs/pr-template).
- Make and validate a change in Claude Code on the web, then continue in a local
  session to open and finish its PR. See
  [cloud sessions](https://shaka.shakacode.com/docs/cloud-sessions).
  Cloud sessions can also open the PR and label it for merge approval.
- Install with the Skills CLI; see
  [install with the Skills CLI](https://shaka.shakacode.com/docs/manual-installation#install-with-the-skills-cli).
  Antigravity users can install with `bin/install --agent antigravity` or the
  Antigravity plugin, and can choose `google/gemini` as a local reviewer.
  Opt-in Antigravity control towers install with `--with-antigravity-towers`;
  see
  [control towers](https://shaka.shakacode.com/docs/control-towers).
- Run `/shaka Finish PR_URL` on a teammate's PR written with another coding
  agent to add Shaka's description and checkpoint, plus fix commits on a
  same-repository branch. Teammates can ask for one with the `ready-for-shaka`
  label. Teams can also require a `shaka/evidence` status before merging. See
  [mixed agent teams](https://shaka.shakacode.com/docs/mixed-agent-teams).
- Shaka can restate the goal before coding and show a documentation draft
  before its slower checks, so you can steer early; see
  [working with Shaka](https://shaka.shakacode.com/docs/working-with-shaka).
  Reply `tour` for an interactive code walkthrough.
- Under Ask, add the `merge-approved` label to switch an eligible PR to Auto
  when its agent resumes; see
  [`merge.preference`](https://shaka.shakacode.com/docs/settings#mergepreference).
  Agents pause when someone else pushes to their task branch. Claude Code users
  can add `shaka claude-stop-hook` as a Stop hook so owed PR work comes back
  before a turn ends.
- Review your delivery across merged PRs: `shaka pr-record report` collects the
  **Not verified** lines it finds, retrospectives can report recurring review
  findings and save their records on an issue, and `shaka pr stats` records CI-to-ready
  and ready-to-merged times.
- Run `shaka help` for a topic index. A general question about Shaka gets
  interactive help instead of a new pull request.
- Flag a task for QA in your first prompt or with the `qa-required` issue
  label, and Shaka holds its merge for approval labels. Read
  [`merge.required_labels`](https://shaka.shakacode.com/docs/settings#mergerequired_labels)
  and [adopt required approval labels](https://shaka.shakacode.com/docs/migration#adopt-required-approval-labels)
  before you update. Private repositories need Contents read access for
  every merge and handoff, including for tasks that are not flagged.
- Name each local reviewer in `review.local_review_agents` by `cli`, list one
  CLI several times with different models, and give a reviewer an optional
  hint that guides selection. Local reviews can run through OpenCode. Your
  machine reviewer list (`~/.agents/shaka/local-reviewers.yml`) can add
  fallback reviewers for a round the repository reviewers cannot fill. Update
  every installation that reads your shared settings before you use `cli` or
  a hint there; older installs refuse them. Check existing reviewer `model`
  values with the target release before switching, because 1.0 refuses some
  names earlier revisions accepted. See
  [`review.local_review_agents`](https://shaka.shakacode.com/docs/settings#reviewlocal_review_agents).
- Shaka recognizes T3 Code sessions under any coding provider. Opt-in T3 Code
  control towers install with `--with-t3-towers`; see
  [control towers](https://shaka.shakacode.com/docs/control-towers). Run
  `/shaka Finish PR_URL` in the chat that wrote a PR with another workflow to
  keep that chat's request and any checks that ran on the published tree.
- Run `shaka stalls OWNER/REPO` to list agent PRs that went quiet; `--post`
  writes an alert comment for each confirmed stall.
- Use `shaka ui-check compose` for annotated before-and-after PNG comparisons.
  UI checks fold the original captures behind a collapsed disclosure.
- Where `walkthrough.publish` is `always`, a Claude Code cloud session can
  publish the walkthrough that comes due, without inline notes. Ask for a
  walkthrough from a local session.
  Cursor cloud agents can follow a setup script for Ruby 3.4 and Shaka; see
  [cloud sessions](https://shaka.shakacode.com/docs/cloud-sessions).
- After accepting each concern it lists, a maintainer can override a
  Simplify/reframe checkpoint on the same commit with
  `disposition.verdict_override`. The checkpoint also flags a skill that
  trusted repository criteria require when the PR does not list it.

### Changed

- A PR description for a task other than a prompt or a numbered GitHub issue
  or PR in the same repository needs exactly one of a safe https task link or a
  visible omission reason. Common description input errors are reported
  together, with each exact overage. When a description has no validation or
  review results of its own and Shaka finds a review the same GitHub account
  published that still covers its commit, it links that review and says why
  it still applies. Descriptions and walkthroughs refuse a
  bare finding ID in the `N3` form in visible prose; describe the finding in
  words.
  When an identity field is unknown, the first line keeps the agent and drops
  the other unknown fields; the full identity appears under **Missing values**.
- Local Codex reviews run without connected ChatGPT apps, web search, or image
  viewing. Read-only shell inspection remains available. With file-backed
  sign-in, they also skip your global `AGENTS.md`.
- Existing 1.x `.agents/shaka/config.yml` files and the commands
  [Update Shaka](https://shaka.shakacode.com/docs/migration#what-stays-compatible-in-1x)
  lists keep working across 1.x updates. Commands Shaka runs for the agent can
  change within 1.x. Use the target release to check settings before
  switching. For team settings, run `shaka seam check --root DIR --ref DEFAULT_SHA`
  and confirm it reports `trusted/ref` for that commit. For individual settings,
  run `shaka seam private check --root DIR --ref DEFAULT_SHA`.
  Follow [Update Shaka](https://shaka.shakacode.com/docs/migration) for upgrade guidance.
- Risk ratings use low, medium, and high. Auto defaults to low-risk changes.
  Higher risk or a missing rating requires explicit attention under the merge
  policy. Required checks and approvals take precedence.
- New individual setups hide the checkout path in unfinished PRs. Your personal
  settings can also hide your checkout path when shared settings would show it.
- Branch installs reuse recent successful update checks. Claude Code installs add
  a chat-start reminder unless you select `--no-session-hook`.
  Published releases stay pinned to the release commit you chose.
- `merge.required_checks` now adds to the checks GitHub requires instead of
  applying only when GitHub requires none. In Shaka's own readiness and merge, a listed check that never reports
  blocks the PR.
- The checkpoint verdict `adequate with accepted gaps` is now `adequate with
  named gaps`; update a custom checkpoint prompt that names the old one. The
  checkpoint also asks for the case against the change and explains each risk
  rating.
- Settings checks refuse YAML merge keys (`<<`), keys tagged other than `!!str`,
  padded `merge.hold_labels` entries, and settings nested over 100 levels.
  Individual `merge.hold_labels` now stop `shaka merge` too.
- A documentation-only update can reuse earlier validation that still applies.
  Review comments are shorter: one line per triage change, and no duplicated coverage.
- Usage-journal comments use a compact compressed format, and `handoff` lists
  a missing usage snapshot as owed work. Older installs ignore the new comments
  until updated. Codex usage through a custom provider is priced when its model
  has OpenAI list rates.
- Update Shaka on every machine that publishes or merges PRs before mixing
  it with older installs. Reviewer values are now `cli[/model]`, and full
  timings live in a linked timings comment with a one-line Time split in the
  description. That comment also records, to the second, when each recent
  wait on you started and ended; see
  [agent time](https://shaka.shakacode.com/docs/reference/timings#agent-time).
- Local review no longer stops after eight commits by default. See
  [`review.local_max_rounds`](https://shaka.shakacode.com/docs/settings#reviewlocal_max_rounds)
  to keep a limit, and for reviews already in progress when you update.
  Review reports show how
  many commits were reviewed, how many reviews started and finished, and
  whether the limit was reached.
- Open decisions and merge warnings that Shaka recorded in the PR
  description block `attention --state merge`, `handoff`, and `merge`. The hosted
  `shaka/evidence` status applies the same check to PRs that owe finish
  evidence once you update its workflow pin; see
  [require a Shaka finish before merge](https://shaka.shakacode.com/docs/settings#require-a-shaka-finish-before-merge).
  The checkpoint proposes cheaper ways to deliver an outcome you asked for
  instead of recommending you drop it.
- Descriptions, walkthroughs, and replies refuse raw HTML tags and comments
  outside code in supplied prose, and name the field.
- The `shaka` CLI loads subcommands on demand, which makes common commands
  start faster. Local validation reports how long each check took and why it
  ran the full suite.
- The hosted Claude review workflow reads current local review comments again
  and names the model that ran. Copy the updated workflow into repositories
  that use it.
- Usage reports price GPT-6.3 Astra.

### Removed

- **Breaking:** Migrate the pilot layout `.agents/agent-workflow.yml` and
  `.agents/bin/` to `.agents/shaka/` before switching to 1.0. Check out Shaka at
  [`a01a3a7`](https://github.com/shakacode/shaka/tree/a01a3a7e9705be165b7bf339b0cc6d2b727ce4d7).
  From that checkout, run `skills/shaka/scripts/shaka seam upgrade --root DIR`
  to preview, then add `--apply --digest PREVIEW_DIGEST`. Validate the converted
  settings with Shaka 1.0 and run the moved commands before merging the settings PR.
- **Breaking:** Replace `wip.include_locations` with `wip.include_checkout_path`.
- **Breaking:** Move paths covered by `merge.auto_max_review_floor` or
  `pr_description.human_review_floors` to `high_risk_areas` or `medium_risk_areas`.
  Then remove those retired keys. Use `merge.auto_merge_max_risk` to set the
  highest risk eligible for Auto. Shaka 1.0 rejects the retired keys. See
  [`merge.auto_merge_max_risk`](https://shaka.shakacode.com/docs/settings#mergeauto_merge_max_risk).

### Fixed

- Installer diagnostics give a recovery command or explain which decision you
  need to make. `shaka doctor --brief` and `shaka install --status` show the main
  issue and its next step; `shaka install --status --json` lists every finding.
  On an older Ruby, the installer suggests mise or rbenv. Interrupted branch
  updates can clean up their temporary worktree. `bin/install --directory`
  aimed at a worktree of the default install gives a next step that works for
  that worktree's state. On Linux and macOS, the installer refuses to clone
  Shaka or update a branch checkout when Git would convert line endings
  (`core.autocrlf=true`) and names the file to change. Its old-Ruby refusal
  prints a rerun command that works.
- In a public repository, `shaka reply` links a cited comment whose author
  `shaka comments` would withhold instead of quoting it. Your own comments
  are still quoted.
- Validation keeps evidence tied to the tested tree and settings. Fixes to a base
  branch are tracked separately when that branch already fails a check.
- Claude Code cloud sessions can read PR status and publish PR descriptions when
  GitHub's GraphQL transport is unavailable. Some other commands still require it.
- With a GitHub App installation token, such as a Cursor cloud agent's, Shaka
  commands that look up their own comments stop with an error that names the
  bot when GitHub reports it, instead of a bare 403.
- `shaka repo view` and the repository check in Claude Code cloud sessions
  read over REST when GitHub refuses GraphQL. `shaka finish` works with
  `gh` 2.45, as on Ubuntu 24.04. On Windows, `shaka update-check` finds `git`
  and `gh`.
- `shaka doctor` no longer reports one Antigravity skill linked from two
  folders as a duplicate, or prints `0 reviewers available` beside a fresh
  host review that remains available. Antigravity 2.0 chats get Shaka titles
  and keep later manual renames.
- Review comments show triage changes in full while the comment fits under
  GitHub's limit. `shaka pr-record report` reads more Markdown forms, and
  `shaka timings report` handles CRLF line endings.

## [0.1.0.pre.1] - 2026-09-16

Reserved the `shaka` name on RubyGems. This prerelease does not include the
current workflow; install from source as described in
[getting started](https://shaka.shakacode.com/docs/getting-started).

[Unreleased]: https://github.com/shakacode/shaka/compare/v1.2.0...HEAD
[1.2.0]: https://github.com/shakacode/shaka/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/shakacode/shaka/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/shakacode/shaka/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/shakacode/shaka/compare/v0.1.0.pre.1...v1.0.0
[0.1.0.pre.1]: https://github.com/shakacode/shaka/releases/tag/v0.1.0.pre.1
