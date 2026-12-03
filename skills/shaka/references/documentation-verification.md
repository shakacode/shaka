# Verify documentation changes

Correct links, rendered pages, and passing code tests catch mechanical problems.
They do not show that someone can find an answer, understand it, or act correctly.
Line counts and token budgets constrain size; they do not establish usefulness.

Before a substantial rewrite, name the audience and a few tasks the document must
support. Map important removed instructions to their new destination, or explain why
they are no longer needed. Preserve direct routes to common tasks and existing anchors.
A shorter page that hides an essential answer is a regression.

Use separate entry points for people and agents, with one maintained source for each
rule. Human guides explain the goal, choices, examples, and recovery. The agent skill
specifies execution order, required references, authority, and stopping conditions;
Fixed `.agents/shaka/bin/` scripts supply repository-specific commands, while `AGENTS.md`
supplies human-only constraints and repository context. An agent can also be a
reader of a human guide, so test that use when it is part of the product.

| Reader and task | Useful evidence |
| --- | --- |
| A person wants to control merging | Starting at the README, finds the merge choice and explains what Ask and Auto authorize, including required approvals. |
| A person wants to install and complete a first task | Follows the guide in a fresh session through a PR; record missing steps, wrong turns, questions, and corrections. |
| A maintainer needs help with review, usage, or upgrades | Finds the named guide from the entry page without knowing filenames or searching the repository. |
| An agent follows the procedure | In an isolated trial, takes the correct actions for a bounded task: preserves review-only scope, points an Ask-ready PR at GitHub merge, and respects Auto's required gates. |
| An agent consumes a rewritten guide | Completes the same representative task with the old and new guide; compare omitted requirements, incorrect actions, interventions, and available usage. |

Give a trial reader the document's normal entry point and task, without extra hints
from its author. Observe what they do and ask them to explain their next action.
An author's walkthrough or another model's prose review can find defects, but is not
a substitute for an observed fresh-reader result. An agent trial does not prove human
readability; a human review does not prove agent execution. Label each kind of evidence.
Use a human trial when making a human-usability claim and an agent trial when changing
execution instructions. Repeat ambiguous agent results before claiming reliability.

Match the effort to the change. A typo or repaired link needs a focused check; a
reorganization needs task-based navigation review; changed procedural instructions
need relevant behavior trials. For comparisons, hold the task, starting state, and
agent model/settings constant where possible. Report the tested revision, reader type,
result, corrections, and evidence gaps on the existing PR. Treat token savings as
secondary to correct task completion and human attention. Do not add wording tests
or infer success from the document's length.

## Skip code validation for documentation-only changes

Use this procedure for later documentation-only updates on an existing
same-repository PR with prior validation evidence. Use Verify's normal
validation commands for the first version and for fork PRs.

Carry forward a passing result or a failure with an explicit maintainer
acceptance that still applies. For any other failed or incomplete result,
use normal Verify, including its base-failure procedure when applicable.

1. Inspect the complete change, including file modes, both sides of renames,
   and staged, unstaged, or untracked work intended for the commit. Treat
   changelogs and ordinary prose as documentation. Use normal validation for
   executable content, test fixtures, agent instructions, build inputs, and
   settings, even when stored in Markdown.
2. Refresh the target branch and verify its current commit. Update a branch
   that is behind before comparing. Use normal validation if you cannot
   verify the target or its ancestry. Compare the proposed head to the last
   head with validation evidence. If the base moved, compare each head's
   patch against its own merge base with the target branch. Confirm that the non-documentation
   parts match and inspect the documentation delta. Check incoming changes to
   the behavior, validation command, settings, and other check inputs. Refresh
   evidence only for checks those changes affect. If the scope is unclear,
   use normal validation.
3. Limit checks for the documentation delta to relevant lint or other
   documentation checks. Complete any validation still owed for existing code
   changes and run repository-required checks, including any required tests
   for the changed docs. When the same limitation still applies, carry the
   accepted failure forward without a rerun or a new decision. For example,
   check that a missing external test environment is still missing. Keep the
   original result, rationale, and any remaining limits on the PR. An expressly
   head-limited decision or a changed acceptance condition follows the
   [base-failure procedure](base-validation-failure.md).
4. Record the docs-only finding, the original validation outcome and tested
   revision, and the documentation checks that ran. Use Verify's normal
   publication when validation binds to the current head. When carrying
   forward validation, put the earlier result and revision in the description's
   evidence.
   - For a CLI review batch with every original result, finish `review
     record` before verifying. Keep every result from the same recorded batch.
     For a clean batch, pass `{"findings":[]}`
     in its content file. Run `evidence verify` with the complete batch
     and omit `--validation`. Expect `not_ready` with only `validation`
     missing and every review `bound`. Replace superseded results.
     After pushing, publish the review normally and pass the complete batch
     to `description` with `--review-result`. Omit `--validation-result`.
   - If a result went missing, look for the original in the
     [review records](local-review.md#recover-review-results). When reviews
     are otherwise current but the complete original result batch is
     unavailable, verify the available results with `evidence bind` before
     pushing. Publish the current-head review comment and link it from the
     description without result flags. Use this route for report-only host
     reviews too.
   - For a permitted review skip, record the reason and publish without
     result flags.
   Readiness requires applicable prior validation, current review evidence or a
   permitted skip, and required hosted checks for the current head. Always-on
   security and trust checks and merge authority still apply.
