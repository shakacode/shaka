# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Covers which revision is matched; installed_skill_test.rb covers reading the files, and
# cli_description_skill_revisions_test.rb covers publication.
class SkillRevisionsTest < Minitest::Test
  include SkillRevisionsSupport

  def test_an_unknown_revision_is_the_commit_that_last_changed_the_skill
    write_and_commit('other/SKILL.md', 'unrelated')

    assert_equal @first, revision(record)
  end

  def test_a_supplied_commit_holding_the_same_files_is_kept_as_written
    head = write_and_commit('other/SKILL.md', 'unrelated')

    [@first, head, head[0, 8]].each do |supplied|
      _content, notes = resolve(record('revision' => supplied))
      assert_equal [supplied, {}], [revision(record('revision' => supplied)), notes]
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

  def test_a_skill_without_a_github_checkout_stays_as_the_agent_reported_it
    FileUtils.mkdir_p(File.join(@home, '.claude/skills/copied'))
    File.write(File.join(@home, '.claude/skills/copied/SKILL.md'), 'copied')

    ['copied', 'missing', 'Undisclosed private skill', '../skills/council', '.'].each do |name|
      assert_unchecked record('name' => name)
    end
    git('remote', 'set-url', 'origin', 'https://gitlab.com/example/skills.git')
    assert_unchecked record
  end

  def test_two_links_to_one_checkout_are_one_copy
    link('.claude/skills')

    assert_equal @first, revision(record)
  end

  def test_two_checkouts_with_different_versions_need_the_commit_that_was_loaded
    FileUtils.cp_r(@checkout, File.join(@home, 'tools/second'))
    link('.claude/skills', File.join(@home, 'tools/second'))
    assert_equal @first, revision(record)

    second = write_and_commit('council/SKILL.md', 'two')
    assert_problem 'hold different versions', record
    [@first, second].each { |commit| assert_equal commit, revision(record('revision' => commit)) }
  end

  def test_shaka_is_left_alone_and_a_supplied_match_is_discarded
    assert_unchecked record('name' => 'shaka', 'source' => 'ShakaCode/shaka')

    content, = Shaka::SkillRevisions.resolve({ MATCHED => { record => 'forged' } }, git: 'git', home: @home)
    assert_equal({ MATCHED => {} }, content)
  end

  def test_nothing_is_checked_without_a_safe_git
    content, notes = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git: nil, home: @home)
    assert_equal [{ 'skills_used' => [record], MATCHED => {} }, {}], [content, notes]
  end
end
