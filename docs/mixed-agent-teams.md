# Bring Shaka to a team that uses other coding agents

You can roll Shaka out to a team without asking anyone to change coding agents. Developers who
use Pi or another tool keep it. Shaka supplies a review and a record on their PRs. Adopt it in three
stages and move to the next one when the team is ready:

1. **Automatic review:** every PR gets a hosted Claude review.
2. **Finish before merge:** someone who uses Shaka adds Shaka's description and checkpoint to a
   teammate's PR.
3. **Require it:** GitHub blocks a merge until a PR has been finished or a writer explains the skip.

Every merged PR then carries the same record: what changed and why, how it was checked, its risk,
and a merge recommendation for its final commit. Reviewers read one format, whatever wrote the code.

## 1. Review every PR automatically

| Who | Does | Gets |
| --- | --- | --- |
| One maintainer | Adds the workflow and its repository secret | A review on every PR, with no change for anyone |
| Everyone else | Nothing | A Claude review on each PR they open |

Ask your agent:

```text
/shaka Add the hosted Claude review workflow
```

In Codex, use `$shaka` instead of `/shaka`.

Most PRs get Claude's full review. A PR whose author already published a Shaka local review with
Claude among its reviewers gets a short pass instead. The workflow skips drafts, Dependabot, and
PRs from forks. See [hosted Claude review](settings.md#hosted-claude-review) for the secret and other limits.

## 2. Finish PRs before merge

| Who | Does | Gets |
| --- | --- | --- |
| The author | Optionally adds the `ready-for-shaka` label | Shaka's description, a checkpoint, and any fixes, on the same PR |
| Anyone who uses Shaka | Runs a finish on the open, ready PR | A PR they can judge from its description |

```text
/shaka Finish https://github.com/OWNER/REPO/pull/N
```

The agent keeps the author's commits and text. It reads the hosted check results, adds its own
description region, and publishes a checkpoint with a merge recommendation. It pushes any fix as a
new commit on the PR's branch, or describes the fix when the PR comes from a fork. It never merges.
The label only asks for a finish; someone still runs the prompt. Search
`is:open label:ready-for-shaka` to find those PRs. See
[finish a teammate's PR](working-with-shaka.md#finish-a-teammates-pr) for what a finish adds and
what it leaves out.

### What a finish adds

[Trial PR #1512](https://github.com/shakacode/shaka/pull/1512) stood in for a teammate's PR.

- **Before:** a short body saying the PR stood in for a teammate's PR and linked to a missing file on
  purpose. It had no checkpoint.
- **After:** a description with Summary, Intent, Risk and review, and Verification sections. It
  states that 6 hosted checks passed and links the commit the finish pushed to fix the link. The
  [checkpoint](https://github.com/shakacode/shaka/pull/1512#issuecomment-7447763440) recommends
  Merge at low risk and names its weakest claim.

## 3. Require a finish

| Who | Does | Gets |
| --- | --- | --- |
| One maintainer | Adds the evidence workflow and requires `shaka/evidence` in the default branch's ruleset | GitHub holds each PR until a finish or a stated skip |
| An author in an emergency | Adds a line such as `Shaka: skip — production outage` to the PR body | A merge without a finish, with the reason shown on the status |

Move to this stage once the team has seen finishes and agrees the record is worth the wait. Ask
your agent:

```text
/shaka Add the Shaka evidence workflow
```

The status passes when a counted checkpoint covers the PR's newest commit and the body holds
Shaka's description. A skip line counts only from an author who can write to the repository, on a
branch in it. Dependabot is exempt. Public repositories need an Actions policy before the workflow
runs. Don't require the status on a branch with a merge queue, because the workflow does not report
on queued commits. See
[require a Shaka finish before merge](settings.md#require-a-shaka-finish-before-merge) for the
setup steps, whose checkpoints count, and what the check does not prove.
