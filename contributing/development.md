# Developing Shaka

Read [AGENTS.md](https://github.com/shakacode/shaka/blob/main/AGENTS.md) before changing the project. Runtime code uses Ruby's
standard library and `gh`; development adds test, lint, and documentation parsers through Bundler.
Install Node.js 22.19 or newer for the Pi extension tests. No npm installation is needed.
The documentation parsers use prebuilt gems on the platforms in `Gemfile.lock`.
When a prebuilt gem is unavailable, installing the development bundle requires
Rust for Commonmarker and a C compiler for Nokogiri.

```bash
.agents/shaka/bin/setup
bundle exec lefthook install
.agents/shaka/bin/test test/repository_config_test.rb
.agents/shaka/bin/validate
```

`setup` installs dependencies for working on Shaka. `bin/install` instead links
Shaka skills into a coding agent's skills directory. `test` accepts test paths;
`validate` chooses appropriate checks. `bin/validate` runs all tests and lint.

`lefthook install` adds Git hooks, once per clone, that check only the files you
change. A commit with a Ruby syntax error, or a RuboCop offence RuboCop cannot
fix, is rejected in seconds, and a push lints the Ruby files its commits
changed. The commit hook also fixes what RuboCop can, adds missing final
newlines, and runs the docs link check when documentation or skills change.
`validate` warns while the hooks are missing. `--no-verify` skips them once.

## Where changes belong

| Location | Purpose |
| --- | --- |
| `docs/` | Product guides and settings |
| `skills/shaka/config/workflow.yml` | Ordered agent instructions |
| `skills/shaka/config/enforcement.yml` | Which rules code or the agent enforces |
| `skills/shaka/references/` | Procedures loaded by skills when needed |
| `skills/shaka/lib/shaka/` | Ruby implementation |
| `contributing/` | Development, packaging, and release guidance |
| `internal/` | Public plans, trials, and temporary migration records |

Run `shaka workflow` and `shaka enforcement` after changing the workflow. Check
relative links and packaged references when moving documentation. A passing
link check does not establish usability; use a representative reader task for
a substantial rewrite. See [configuration internals](configuration-internals.md)
for parser and policy boundaries.

## Editing skill instructions

We recommend Lauren Tan's [Unslop checklist](https://github.com/cursor/plugins/blob/2d63484fd8cfee92618c79d2131d5e53822cb40f/pstack/skills/unslop/SKILL.md)
as an optional editing pass on changed skill prose. Read the old and new
instructions against the same task. Can the agent still tell who acts, what
triggers the step, which command to run, and when to stop or ask for approval?
Keep a warning if it names a
plausible mistake. For example, a walkthrough of a merged PR needs the comparison
recorded for that PR even if the default branch has moved.

Shaka adapts parts of the checklist for PR descriptions and checkpoint reports.
The packaged [writing guide](../skills/shaka/references/writing.md) contains
those defaults. Contributors can use the upstream checklist without installing it.
