# frozen_string_literal: true

require_relative 'skill_revisions_support'
require 'shaka/publication/publication'

# Covers the lookup against real Git checkouts; cli_description_skill_revisions_test.rb covers publication.
class SkillRevisionsTest < Minitest::Test
  include SkillRevisionsSupport

  MATCHED = Shaka::SkillRevisions::MATCHED

  def test_an_unknown_revision_is_the_commit_that_last_changed_the_skill
    write_and_commit('other/SKILL.md', 'unrelated')

    assert_equal @first, revision(record)
  end

  def test_a_supplied_commit_holding_the_same_files_is_kept_as_written
    head = write_and_commit('other/SKILL.md', 'unrelated')

    [@first, head, head[0, 8]].each do |supplied|
      content, notes = resolve(record('revision' => supplied))
      assert_equal [supplied, [['council', supplied]], {}],
                   [content['skills_used'].first['revision'], content[MATCHED], notes]
    end
  end

  def test_a_supplied_revision_with_other_files_or_no_commit_is_reported_and_left_alone
    write_and_commit('council/SKILL.md', 'two')

    [@first, 'f' * 40, 'main', 'HEAD', '1.3.1', '--all'].each do |supplied|
      assert_problem 'missing or differs', record('revision' => supplied)
    end
  end

  def test_a_different_source_is_reported_without_naming_the_installed_repository
    ['local', 'UNKNOWN', 'other/skills'].each do |source|
      note = assert_problem('different repository', record('source' => source))
      refute_includes note, 'example/skills'
    end
  end

  def test_a_source_may_be_a_github_link_a_folder_or_another_case
    ['https://github.com/example/skills', 'example/skills/council', 'Example/Skills'].each do |source|
      assert_equal @first, revision(record('source' => source)), source
    end
  end

  def test_uncommitted_edits_to_the_skill_match_no_commit
    write('other/notes.md', 'elsewhere')
    assert_equal @first, revision(record)

    write('council/SKILL.md', 'edited')
    assert_problem 'uncommitted changes', record
  end

  def test_a_skill_without_a_github_checkout_stays_as_the_agent_reported_it
    FileUtils.mkdir_p(File.join(@home, '.claude/skills/copied'))
    File.write(File.join(@home, '.claude/skills/copied/SKILL.md'), 'copied')

    ['copied', 'missing', 'Undisclosed private skill', '../skills/council', '.'].each do |name|
      assert_unchecked record('name' => name)
    end
    git('remote', 'set-url', 'origin', 'https://gitlab.com/example/skills.git')
    assert_unchecked record
  end

  def test_two_links_to_one_checkout_are_one_copy_but_two_checkouts_need_a_revision
    link('.claude/skills')
    assert_equal @first, revision(record)

    FileUtils.rm(File.join(@home, '.claude/skills/council'))
    FileUtils.cp_r(@checkout, File.join(@home, 'tools/second'))
    link('.claude/skills', File.join(@home, 'tools/second'))
    assert_problem 'more than one checkout', record
  end

  def test_a_companion_result_follows_the_revision_that_was_filled_in
    entry = { 'skill' => 'council', 'revision' => 'UNKNOWN' }
    content, = Shaka::SkillRevisions.resolve(
      { 'skills_used' => [record], 'companion_results' => [entry, entry.merge('source' => 'other/skills')] },
      git: 'git', home: @home
    )

    revisions = content['companion_results'].map { |item| item['revision'] }
    assert_equal [@first, 'UNKNOWN'], revisions
  end

  def test_shaka_and_missing_records_are_left_alone_and_a_supplied_match_is_discarded
    shaka = record('name' => 'shaka', 'source' => 'ShakaCode/shaka')
    assert_unchecked shaka

    content, = Shaka::SkillRevisions.resolve({ MATCHED => [%w[council forged]] }, git: 'git', home: @home)
    assert_equal({ MATCHED => [] }, content)
  end

  def test_nothing_is_checked_without_a_safe_git
    content, notes = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git: nil, home: @home)
    assert_equal [{ 'skills_used' => [record], MATCHED => [] }, {}], [content, notes]
  end

  private

  def resolve(record) = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git: 'git', home: @home)

  def revision(record) = resolve(record).first['skills_used'].first['revision']

  def assert_problem(text, record)
    content, notes = resolve(record)
    assert_equal [[record], []], content.values_at('skills_used', MATCHED)
    note = notes.fetch('skill_revisions').first.fetch('problem')
    assert_includes note, text
    note
  end

  def assert_unchecked(record)
    assert_equal [{ 'skills_used' => [record], MATCHED => [] }, {}], resolve(record), record['name']
  end
end
