# Summarize a council on the PR

Add a few sentences to the single line in `verification.summary`, preserving any
required evidence. It appears below **Validation and review**. Label each council
**advisory** or **formal**. Only published Shaka council reports count as formal
review. Scores never do.

- Link the reviewed commit or put its SHA in a code span. For an unknown
  revision, put `UNKNOWN` in a code span. If the PR head differs, name both
  commits and say what you verified on the head and whether the council reviewed it.
- On refresh, check the previous summary for decisions and disagreements.
  Keep relevant open and declined findings visible even if a later round omits
  them. Mark unverified claims as previously reported. Explain changed decisions.
- Pair consequential findings with the resulting changes. Give the reason for
  declined suggestions, including remaining polish disagreements. Name open
  questions, next steps and council gaps without repeating `verification.not_verified`.
- Name each failed or missing provider. Even a completed review can lack usage.
  Label council cost as complete, partial (name omitted providers or say they're
  unknown), or `UNKNOWN` if unavailable. Never count missing usage as zero.

Fold supporting detail, earlier rounds and scores into Review history in `details`. Link to an
external score table instead of copying it.
Leave sections outside Shaka's markers intact. Keep private discussion out.
