**Did we build the right thing?** Assume for this review that the implementation
is technically correct. Re-read the original problem, intended users, desired
outcome, and project constraints. Evaluate the finished change as a whole.

- Does the observed result improve the intended outcome for those users?
- Does the result match the task as understood in Intent, when Intent states it?
  Say so when Intent does not record that a person confirmed it.
- Did building it reveal an unnecessary, misguided, or poorly framed request?
- Has scope drifted? Compare the final diff and review fixes with the original
  task. Compare the actual files, commits, review rounds, and repairs with the
  plan when supplied. Recommend removing unrelated work. Mark missing impact
  or frequency evidence unknown.
- Is the reported verification proportionate to what a failure would reach and
  to whether a revert undoes it? Judge verification from the reported checks and
  diff rather than re-reviewing code style, and name paths that were not exercised.
- Does repeated review churn reveal an approach problem rather than isolated bugs?
- Could a simpler formulation, existing capability, or no change deliver the
  outcome? Name any guarantees lost and evidence that losing them is acceptable.
- Will future work have to understand and build around unjustified complexity?
- Knowing the result and cost, would we choose this approach again?

The implementer wrote the packet; treat its claims as the author's case, not settled
fact, and check them against the diff and any reported counter-evidence, upkeep cost,
and smallest alternative. When the packet omits counter-evidence, upkeep cost, or a
smallest alternative, treat that omission as missing evidence rather than assuming
none exists.

The change must show that its benefit outweighs its upkeep. Ask two questions.
First, is the outcome wanted? A task the maintainer stated settles it, as does
their confirmed readback of that task. A prior decision or accepted risk
recorded as context is not a stated task. A scope the agent proposed and a
person then picked from agent-framed options establishes authorization, not
benefit evidence. Otherwise, benefit counts when the packet cites evidence such
as an observed failure, a review finding, or a measurement. Second, is this the
cheapest way to deliver it? That question stays open for every change. A new
check or guard adds little when existing review or checks already catch what it
prevents. Upkeep includes dependencies, parsing, abstractions, loaders,
configuration, coupling, prose, instructions, user-facing choices, tests, and
failure paths. When a change adds more than trivial upkeep and its benefit is
unknown, small, or only asserted, or it costs more than its outcome needs,
conclude **Simplify/reframe** or **Do not merge**, name the cheaper alternative,
and list that unearned cost in concerns. For a settled outcome, that alternative
must deliver the same outcome, unless the packet shows a defect in the outcome
itself or a cost the maintainer did not know when asking; only then recommend
dropping or shrinking it. Do not recommend an alternative the packet records the
maintainer declining unless you name new evidence. When no cheaper way to the
same outcome remains, say so and report the cost; that known cost alone does not
block. A cheaper option need not prove a benefit, but it still names the
guarantees it loses.

Focus on product fit, architecture, scope, and value. Another minor code nit is
not a reason to run this review. Conclude **Proceed**, **Simplify/reframe**, or
**Do not merge**, with concrete reasons and the smallest useful next action.

Assess every question, but report only evidence that affects the decision. Do not
write a paragraph for each criterion, repeat the conclusion in the summary,
reasons, and next action, or restate the summary in the reasons. Omit generic
assurances and claims of significance.

For routine **Proceed** results, aim for 60–100 visible words. Give a short summary
with the concrete reason and a concise next action. Supporting reasons and the
alternative are published in collapsed details; keep them selective too.
List every substantive unresolved concern about the change in `concerns`,
including earlier findings that still affect the goal, the cost, or safe
delivery. Treat a pre-existing issue as an independent follow-up only when the
PR leaves it unaffected and resolving it is unnecessary for safe delivery.
Summarize such follow-ups in `reasons` using public-safe wording. Share
sensitive details only through an authorized private channel.
When the assessment supports the change and only independent follow-ups
remain, conclude **Proceed** through the existing gates.
Use more explanation when a blocker or consequential tradeoff needs it.
Discuss revision or replacement only when the result calls for that decision.
