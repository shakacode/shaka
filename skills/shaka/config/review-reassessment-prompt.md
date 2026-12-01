**Ready task-reassessment prompt:**

> Local review hit the {{cap_name}} with these unresolved defects: {{defects}}
>
> Name the behavior behind recurring findings and the decision blocking progress.
> If ownership is disputed, recommend which component should own the behavior and why.
> Check for conflicting requirements, oversized scope, or an infeasible constraint.
>
> Propose the smallest viable revision or split and say what it would lose.
> For any recovery or safety guarantee at stake, cite the failure case or test that
> shows why it matters. Say whether the loss is acceptable and what evidence is missing.
