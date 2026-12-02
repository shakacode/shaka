# Shared writing rules

- Use these rules for PR descriptions, checkpoint reports, and other publication prose.
- When trusted `AGENTS.md` exists, read its writing preferences and any Markdown
  style file it explicitly points to. Those preferences take precedence; current
  task instructions can refine them.

## Plain language and organization

- Prefer lists for instructions, findings, and explanations with multiple points.
  Use numbered lists when order matters or readers need to refer to individual points.
  Let the findings determine the number of items. Name the actual cases in a list
  and use a range only when the endpoints share a scale.
- Lead with the outcome its reader notices.
- Back a claim with the observation, source, or measurement that supports it.
  For example, replace "significantly faster" with the measured time when available.
  If nobody measured it, say what changed and what remains unknown. Cut a trailing
  claim such as "improving reliability" unless you can name the failure it prevents.
- Make each sentence readable alone. Name its subject with a short noun, and start no
  sentence with it, this, that, or such. Move a long qualifier into its own sentence.
- Give each sentence one main idea and a clear subject and verb. Keep the articles
  and verbs a reader needs. Spell out a sequence that arrows or shorthand obscure.
- Make the subject a person who acts, or a thing doing what things do. Do not give
  a repository, setting, or file a person's verb such as "see" or "know".
  - Instead of: “A repository can now name the providers whose reviewers read
    every commit, and see on the PR when one could not.”
  - Write: “Maintainers can now list the AI providers that review every commit.
    When one cannot review, the review comment says so.”
- Put a condition before the instruction or behavior it limits: "When the base
  is stale, rebase first," not "Rebase first when the base is stale."
- Keep the space between sentences empty. Skip a lead-in that announces the next
  sentence and a closing sentence that restates the last.
- State the change directly. Drop stock contrasts, metaphors, and stacked hedges.
  Keep qualifications that change when a claim holds.
- When the order already shows the relation, drop "therefore", "thus", "so",
  "however", and "but", and split the joined clauses into separate sentences.
- Prefer a concrete verb such as "uses" or "runs". Explain unfamiliar project
  terms through the behavior they name. Use the same name for the same thing.
- In prose you supply, use sentence case for headings and straight quotation marks.
  Split asides into sentences. Use colons for lists or examples. Skip decorative
  emoji, bold labels that repeat their bullet, and emphasis on ordinary terms.
  Preserve quotations, required fields, and formatting that Shaka supplies.
- Write a question for a person by the
  [question rules](delivery.md#when-the-agent-asks-questions).
- Explain a PR’s problem and benefit for a maintainer who has not read the issue or design.
  For preparatory work, connect this part to the later user outcome.
- Keep exact commands, identifiers, risks, and evidence intact.
- Delete greetings, praise, and claims of significance that add no information.
  State each visible conclusion once; different wording or labels do not add meaning.
- Describe observable behavior rather than implementation jargon. For example:
  - Instead of: “Tier 3 needs a bounded reader for native events.”
  - Write: “We need to test whether agents follow the PR workflow, including waiting
    for merge permission. The PR reads Codex’s reported activity for those tests.
    Running and grading the full workflow remains future work.”
- Keep explanations proportional to the change. Keep the average sentence under
  about 15 words; no sentence should need more than 25. Keep paragraphs to about
  four sentences when prose is useful.
- Revise by deleting first. Ask whether the reader will follow each sentence,
  not whether they could.

## Squash commit messages

- After the outcome, name the failure the change ends.
- State the outside fact behind a change before the change, such as "Windows
  ignores shebang lines."
- When three or more changes touch one area, give the area a short label line
  and list one change per bullet. List known limits and follow-up issues the
  same way, each bullet a full sentence with its own verb. Put a blank line
  before each label line, or the helper joins it to the bullet above.
- Say what each change does, not what the diff adds. Name another PR or issue
  only with what it did, since a bare number means nothing in `git log`.
  - Instead of: “It shows one before-and-after rewrite from #1242.”
  - Write: “Squash messages now replace internal terms with what each part
    does.”
  - `squash-message` and ready checkpoint publication list each standalone
    `#N` or `owner/repo#N` reference but the PR's own under
    `squash_message_references`. Keep a number that a closing keyword
    introduces, such as `Fixes`, `Closes`, `Resolves`, or `Part of`, and
    ignore one inside a URL. When another number lacks what that PR did, add
    it or drop the number, then publish again.
- Replace internal terms with what the part does.
  - Instead of: “Without a job, only a leader Ruby has not reaped is ended,
    through Ruby's own handle.”
  - Write: “When no job is available, a stop ends only the process Shaka
    started for the check, and only while Ruby still holds its handle.”
