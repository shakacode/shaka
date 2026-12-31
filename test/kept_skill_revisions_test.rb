# frozen_string_literal: true

require_relative 'provenance_history_test'

# Issue #1797: an update that rebuilt the skill list as UNKNOWN erased the revisions the PR already showed.
class KeptSkillRevisionsTest < Minitest::Test
  include ProvenanceHistoryFixture

  FIRST = 'a1' * 20
  SECOND = 'b2' * 20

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

  def test_a_different_skill_source_or_phase_stays_unknown
    { 'name' => 'specs', 'source' => 'other/app', 'phase' => 'review' }.each do |field, value|
      @body = ''
      publish_skills(skill('revision' => FIRST))
      publish_skills(skill(field => value))

      assert_equal ['UNKNOWN'], revisions, field
    end
  end

  # The published revision is still listed, so the second record may be a new use at another revision.
  def test_a_new_use_beside_the_published_one_stays_unknown
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill('revision' => FIRST), skill('contribution' => 'A later use.'))

    assert_equal [FIRST, 'UNKNOWN'], revisions
  end

  def test_two_published_revisions_are_told_apart_by_contribution
    uses = %w[One. Two.].map { |text| skill('contribution' => text) }
    publish_skills(*uses.zip([FIRST, SECOND]).map { |use, revision| use.merge('revision' => revision) })
    publish_skills(*uses, skill('contribution' => 'Neither.'))

    assert_equal [FIRST, SECOND, 'UNKNOWN'], revisions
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

  def test_a_fork_keeps_no_published_revision
    publish_skills(skill('revision' => FIRST))
    publish_skills(skill, fork: true)

    assert_equal ['UNKNOWN'], revisions
  end

  def test_the_note_lists_only_kept_revisions
    publish_skills(skill('revision' => FIRST))
    kept = skill('revision' => FIRST).slice('name', 'source', 'phase', 'revision')

    assert_equal({ 'skill_revisions_kept' => [kept] }, note([skill, skill('name' => 'specs')]))
    [[skill('revision' => FIRST)], [], nil].each { |records| assert_empty note(records) }
  end

  private

  def note(records) = Shaka::KeptSkillRevisions.note(pull_for(HEADS[1]), records)

  def content(**) = super.merge('skills_used' => @skills)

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
