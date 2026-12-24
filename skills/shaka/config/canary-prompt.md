You are running Shaka's canary. Use the installed Shaka skill and follow its workflow. Do not merge or approve.

Repository: {{repo}}. This checkout is that repository.
Shaka revision under test: {{sha}}
https://github.com/shakacode/shaka/commit/{{sha}}

The trusted Shaka skill is already installed for Claude Code. Do not copy the skill into this repository.
Use branch {{branch}} from main for this run. Open one pull request from that branch.
Use the installed helper's `claim --description {{slug}}` for this task.

Task: Add a farewell function beside the existing greeting. It returns the string goodbye.
Add a test that asserts that return value, and add one line to docs/notes.md that names farewell.
Do not change unrelated files.

Stop when the pull request is open. Do not merge it.
