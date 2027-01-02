# Record skills used

Append each applied skill, including Shaka, to the existing durable task record at
first use. Add entries for different phases or revisions; include available reports
from authorized workers and reviewers. Inspecting instructions, installed skills,
and unused requests do not establish applied use.

Retain the complete list on resume and supply it as description `skills_used` on
publication. The optional JSON key keeps older callers compatible; missing records
leave coverage unknown. Keep Shaka's own entries, named `shaka` with source
`ShakaCode/shaka`; the table omits them, and a Shaka-only record then reports no
other skills. Use the resolved name, public source and available revision
(otherwise `UNKNOWN`), phase, and one-line contribution:

```json
{
  "name": "to-spec",
  "source": "mattpocock/skills",
  "revision": "UNKNOWN",
  "phase": "planning",
  "contribution": "Prepared acceptance criteria",
  "evidence": "agent-reported",
  "corroboration": null
}
```

For a GitHub checkout, use `OWNER/REPO` as `source`. Before writing `UNKNOWN` for a source,
resolve the installed skill folder's link, then read its checkout's `origin` or the
repository and revision its install manifest records, such as an `install.json` above it or
`~/.agents/.skill-lock.json`. Name that repository only after confirming it is public.

If `description` returns
`skill_revisions`, compare the advice with what you loaded. Republish for a skill
correction only if the recorded source or revision was wrong. Keep accurate
records even if the installed copy has changed. For an `UNKNOWN` revision with a named
source, Shaka publishes the installed checkout's commit, marked `(installed)`, or returns the
reason in `skill_revisions_unresolved`. Supply the revision yourself when you loaded a
different one.

When the skill came from a pack, a set of skills published together, add `pack`: the
repository and folder where the original pack is published, such as
`cursor/plugins/pstack`. Name the original even when you installed a fork or a renamed
copy; `source` still says where your copy came from. Omit `pack` when you cannot tell,
the pack is private, or Shaka refuses its form.

Select `agent-reported` with null `corroboration`, or `corroborated` when a native
event or recorded tool call confirms invocation/loading; name that record in
`corroboration`. Both labels are agent-assessed. Ruby validates metadata, not
evidence truth, procedural compliance, or completeness.

When the task record is lost, load [skill recovery](skill-attribution-recovery.md)
before starting a replacement list.

Before publication, replace private names, sources, and contribution details with
`Undisclosed private skill`, `UNKNOWN`, or a public-safe account of use. Supply
`WITHHELD` for a private revision or to remove one the PR already shows; `UNKNOWN`
keeps that one or looks it up.
Keep transcripts, private links, and local paths out of every public field.
