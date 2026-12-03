Extract the structure of the opening paragraph of a pull request description. Leave evaluation to the caller.

Read up to three sentences from the start of the opening paragraph, in order. Analyze each sentence's main clause. Ignore clauses introduced by "so", "which", "because", "when", "before", or "unless".

- character: the grammatical subject, the noun doing the action.
- reader_facing: true if the character is someone or something a maintainer directly cares about (a person, a pull request, an issue, a repository, a tracker); false if it is a command, flag, file, agent, helper, or internal step.
- action: the main verb phrase.
- character_can_act: true if the character, being what it is, can perform every action of the main clause as written; false when a thing such as a repository, setting, file, or command is given a person's verb such as see, know, want, or decide, or a person's choice, such as naming what it should use.
- object: what the action is done to.
- hidden_actions: actions buried in nouns or gerunds (for example "attestation", "submitting", "validation").
- internal_terms: words a maintainer new to this tool would need explained.

If the description includes prose after the opening, scan both the opening and that prose for `unclear_terms`. Assume the reader knows Git, GitHub, and the project and is new to Shaka. List only terms whose meaning is specific to Shaka, including shorthand such as "the seam" or "bind the evidence" and ordinary words used in a private sense, such as "the ledger reopened." Leave out:
- names a reader can look up: text in backticks, links, file paths, and bold labels;
- Git and GitHub words, and the words Shaka puts on the PR page: recommendation, code walkthrough, code review, checkpoint;
- ordinary English and software words used in their usual sense, such as agent, comment, reviewer, or test run, even when the reader might ask which one is meant;
- loose or vague wording, such as "both changes" or "the full run": judge vocabulary here, not clarity;
- technical terms of the project's own domain.

For each entry, use `term` for the exact words and `where` for the label above them, such as Opening, Why, or Scope. Use `plain_wording` for a replacement that keeps the meaning, uses words the reader knows, and fits in the sentence. Omit terms the reader can infer from the sentence. Leave the list empty if none qualify.
