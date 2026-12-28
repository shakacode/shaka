# Summarize a council on the PR

Add a few sentences to the single line in `verification.summary`, preserving any
required evidence. It appears below **Validation and review**. Label each council
**advisory** or **formal**. Only published Shaka council reports count as formal
review. Scores never do.

- Cite the reviewed commit with a link or code span. If unknown, write `UNKNOWN`.
  On each refresh, distinguish earlier findings from what you verified on the
  current head. Name both commits if they differ. Say when the council's
  review of that head is missing or unknown.
- Pair consequential findings with the resulting changes. Give the reason for
  declined suggestions, including remaining polish disagreements. Name open
  questions, the next step and what you couldn't verify.
- Name each failed or missing provider. Even a completed review can lack usage.
  Label council cost as complete, partial (name omitted providers or say they're
  unknown), or `UNKNOWN` if unavailable. Never count missing usage as zero.

Fold earlier rounds and scores into Review history in `details`. Link to an
external score table instead of copying it.
Leave sections outside Shaka's markers intact. Keep private discussion out.
