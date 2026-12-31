# frozen_string_literal: true

require_relative 'provenance_history_test'

# Publishes the same description again with other skill records.
module SkillPublishing
  include ProvenanceHistoryFixture

  FIRST = 'a1' * 20
  SECOND = 'b2' * 20

  private

  def note(records) = Shaka::KeptSkillRevisions.note(pull_for(HEADS[1]), records)

  def content(**)
    super.merge({ 'skills_used' => @skills, 'summary' => @summary, 'companion_results' => @companions }.compact)
  end

  def publish_skills(*skills, **)
    @skills = skills
    publish(HEADS[0], **)
  end

  def revisions = @body.lines.grep(/\A\| (?:rails|specs) \|/).map { |row| row[/\b(?:\h{40}|UNKNOWN)\b/] }

  def skill(changes = {})
    { 'name' => 'rails', 'source' => 'example/app', 'revision' => 'UNKNOWN', 'phase' => 'implementation',
      'contribution' => 'Checked the route.', 'evidence' => 'agent-reported', 'corroboration' => nil }.merge(changes)
  end
end

# Issue #1797: an update that rebuilt the skill list as UNKNOWN erased the revisions the PR already showed.
class KeptSkillRevisionsTest < Minitest::Test
  include SkillPublishing

  def test_an_unknown_keeps_the_published_revision_across_updates
    publish_skills(skill('revision' => FIRST))
    2.times { publish_skills(skill('contribution' => 'Reworded.')) }

    assert_equal [FIRST], revisions
  end

  def test_a_supplied_revision_replaces_the_published_one
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('revision' => SECOND))

    assert_equal [SECOND], revisions
  end

  # Privacy corrections need a value that never brings the old revision back.
  def test_a_withheld_revision_leaves_the_table_for_good
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('revision' => 'WITHHELD'))
    assert_empty note([skill('revision' => 'WITHHELD')])
    refute_includes @body, FIRST

    publish_skills(skill)
    assert_includes @body, '| WITHHELD |'
  end

  def test_a_different_skill_source_or_phase_stays_unknown
    { 'name' => 'specs', 'source' => 'other/app', 'phase' => 'review' }.each do |field, value|
      @body = ''
      publish_skills(skill('revision' => FIRST))
      publish_skills(skill(field => value))

      assert_equal ['UNKNOWN'], revisions, field
    end
  end

  # A PR about this table may quote one in its summary; only the generated table is evidence.
  def test_an_example_table_in_the_summary_is_not_read
    publish_skills(skill('revision' => SECOND))
    @summary = "A summary.\n\n```html\n#{@body[%r{<details>\n<summary>Skills used</summary>.*?</details>}m]}\n```"
    publish_skills(skill('revision' => FIRST))
    assert_equal [SECOND, FIRST], revisions
    publish_skills(skill)

    assert_equal [SECOND, FIRST], revisions
  end

  def test_cells_the_table_escapes_still_match
    awkward = skill('name' => 'a|b \\| `c|d` <e> &amp;', 'source' => 'x | y')
    publish_skills(awkward.merge('revision' => 'v1 | <2>'))
    rendered = publish_skills(awkward)

    assert_includes rendered, '| v1 \| &lt;2&gt; |'
  end

  def test_the_pack_column_does_not_shift_the_match
    publish_skills(skill('revision' => FIRST, 'pack' => 'cursor/plugins/pstack'))
    publish_skills(skill)

    assert_equal [FIRST], revisions
  end

  def test_a_body_stored_with_crlf_line_ends_still_matches
    publish_skills(skill('revision' => FIRST))
    @body = @body.gsub("\n", "\r\n")
    publish_skills(skill)

    assert_equal [FIRST], revisions
  end

  def test_a_cell_someone_blanked_on_github_is_not_a_revision
    publish_skills(skill('revision' => FIRST))
    @body = @body.sub(FIRST, '')
    publish_skills(skill)

    assert_equal ['UNKNOWN'], revisions
  end

  def test_a_fork_keeps_no_published_revision
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill, fork: true)

    assert_equal ['UNKNOWN'], revisions
  end

  def test_the_note_lists_only_kept_revisions
    publish_skills(skill('revision' => FIRST))
    kept = skill('revision' => FIRST).slice('name', 'source', 'revision', 'phase', 'contribution')

    assert_equal({ 'skill_revisions_kept' => [kept] }, note([skill, skill('name' => 'specs')]))
    [[skill('revision' => FIRST)], [], nil].each { |records| assert_empty note(records) }
  end
end

# A revision credited to the wrong use would be a false record, so an unclear match stays UNKNOWN.
class AmbiguousSkillUsesTest < Minitest::Test
  include SkillPublishing

  # The published revision is still listed, so the second record may be a new use at another revision.
  def test_a_new_use_beside_the_published_one_stays_unknown
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('revision' => FIRST), skill('contribution' => 'A later use.'))

    assert_equal [FIRST, 'UNKNOWN'], revisions
  end

  def test_a_new_use_that_takes_over_the_old_wording_stays_unknown
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('revision' => FIRST, 'contribution' => 'Reworded.'), skill)
    assert_equal [FIRST, 'UNKNOWN'], revisions

    @body = ''
    uses = [skill('revision' => FIRST), skill('revision' => FIRST, 'contribution' => 'Another.')]
    publish_skills(*uses)
    publish_skills(uses.first, uses.last.merge('revision' => 'UNKNOWN'))
    assert_equal [FIRST, FIRST], revisions
  end

  def test_two_published_revisions_are_told_apart_by_contribution
    one, two, neither = %w[One. Two. Neither.].map { |text| skill('contribution' => text) }
    publish_skills(one.merge('revision' => FIRST), two.merge('revision' => SECOND))
    kept = note([neither, two, one])['skill_revisions_kept']
    publish_skills(neither, two, one)

    assert_equal ['UNKNOWN', SECOND, FIRST], revisions
    assert_equal([['Two.', SECOND], ['One.', FIRST]], kept.map { |use| use.values_at('contribution', 'revision') })
  end

  def test_two_unknown_uses_do_not_share_one_published_revision
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('contribution' => 'Reworded.'), skill('contribution' => 'A later use.'))
    assert_equal %w[UNKNOWN UNKNOWN], revisions

    @body = ''
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('contribution' => 'A later use.'), skill)
    assert_equal ['UNKNOWN', FIRST], revisions
  end

  def test_uses_the_update_cannot_tell_apart_stay_unknown
    publish_skills(skill('revision' => FIRST))
    twins = [skill, skill('evidence' => 'corroborated', 'corroboration' => 'Native event')]

    assert_empty note(twins)
    publish_skills(*twins)
    assert_equal %w[UNKNOWN UNKNOWN], revisions
  end
end

# A companion run shows the revision its skill's row shows, and matches skills exactly as it did before.
class CompanionRunRevisionTest < Minitest::Test
  include SkillPublishing

  def test_a_run_names_the_kept_revision
    publish_skills(skill('revision' => FIRST))
    [companion, companion('revision' => 'UNKNOWN')].each do |entry|
      @companions = [entry]
      assert_includes publish_skills(skill), "**Revision:** #{FIRST}"
    end
  end

  def test_a_run_that_matched_one_supplied_record_still_does
    review = skill('phase' => 'review', 'revision' => SECOND)
    publish_skills(skill('revision' => FIRST))
    @companions = [companion('revision' => 'UNKNOWN')]

    assert_includes publish_skills(skill, review), "**Revision:** #{FIRST}"
  end

  # Both records name one identity as supplied, but only one of them took a published revision.
  def test_a_run_stays_unknown_when_its_records_show_different_revisions
    publish_skills(skill('revision' => FIRST))
    @companions = [companion]

    assert_includes publish_skills(skill, skill('phase' => 'review')), '**Revision:** UNKNOWN'
  end

  def test_a_run_that_names_no_supplied_record_is_still_refused
    @companions = [companion('revision' => 'UNKNOWN')]
    error = assert_raises(Shaka::Error) { publish_skills(skill('revision' => FIRST)) }

    assert_includes error.message, 'matches no skills_used record'
  end

  private

  def companion(changes = {})
    { 'skill' => 'rails', 'command' => 'bin/check', 'checked' => 'Routes.', 'result' => 'Passed.',
      'not_covered' => 'Mailers.', 'commit' => HEADS[0], 'artifacts' => [] }.merge(changes)
  end
end
