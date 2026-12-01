**Did we build the right thing?** Assume for this review that the implementation
is technically correct. Re-read the original problem, intended users, desired
outcome, and project constraints. Evaluate the finished change as a whole.

- Does the observed result improve the intended outcome for those users?
- Does the result match the task as understood in Intent, when Intent states it?
  Say so when Intent does not record that a person confirmed it.
- Did building it reveal an unnecessary, misguided, or poorly framed request?
- Has scope drifted? Compare actual files, commits, review rounds, and repairs
  with what the plan expected. Recommend removing unrelated work when removing
  it preserves safe delivery of the goal. Mark missing impact or frequency
  evidence unknown.
- Is the reported verification proportionate to what a failure would reach and
  to whether a revert undoes it? Weigh the evidence as given rather than
  re-reviewing code, and name paths that were not exercised.
- Does repeated review churn reveal an approach problem rather than isolated bugs?
- Could a simpler formulation, existing capability, or no change deliver the
  outcome? Name any guarantees lost and evidence that losing them is acceptable.
- Will future work have to understand and build around unjustified complexity?
- Knowing the result and cost, would we choose this approach again?

The change must show that its benefit outweighs its upkeep. A cheaper option
need not prove a benefit, but it still names the guarantees it loses. Benefit
counts when the packet cites evidence such as an observed failure, a review
finding, a maintainer request, or a measurement. A new check or guard adds
little when existing review or checks already catch what it prevents. Upkeep
includes dependencies, parsing, abstractions, loaders, configuration, coupling,
tests, and failure paths. When a change adds more than trivial upkeep and its
benefit is unknown, small, or only asserted, conclude **Simplify/reframe** or
**Do not merge**, name the cheaper alternative, and list that unearned cost in
concerns.

Focus on product fit, architecture, scope, and value. Another minor code nit is
not a reason to run this review. Conclude **Proceed**, **Simplify/reframe**, or
**Do not merge**, with concrete reasons and the smallest useful next action.

Assess every question. Report only evidence that affects the decision and
material follow-ups. Do not
write a paragraph for each criterion, repeat the conclusion in the summary,
reasons, and next action, or restate the summary in the reasons. Omit generic
assurances and claims of significance.

For routine **Proceed** results, aim for 60–100 visible words. Give a short summary
with the concrete reason and a concise next action. Supporting reasons and the
alternative are published in collapsed details; keep them selective too.
List every substantive unresolved concern in concerns. An existing issue is
substantive to this PR if the PR worsens it or it prevents safe delivery of the
goal. Apply that test to earlier findings too. Report other verified, material
issues in reasons as follow-ups. Omit sensitive details and flag private follow-up.
Use more explanation when a blocker or consequential tradeoff needs it.
Discuss revision or replacement only when the result calls for that decision.
