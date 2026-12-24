# frozen_string_literal: true

require_relative 'skill_revisions_support'
require 'shaka/publication/publication'

# Covers the lookup against real Git checkouts; cli_description_skill_revisions_test.rb covers publication.
class SkillRevisionsTest < Minitest::Test
  include SkillRevisionsSupport

  MATCHED = Shaka::SkillsUsed::MATCHED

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

  def test_an_edited_skill_matches_no_commit_even_when_status_hides_the_edit
    write('other/notes.md', 'elsewhere')
    assert_equal @first, revision(record)

    write('council/SKILL.md', 'edited')
    ['--no-assume-unchanged', '--assume-unchanged', '--skip-worktree'].each do |flag|
      git('update-index', flag, 'council/SKILL.md')
      assert_problem 'changes that no commit holds', record
    end
  end

  def test_an_extra_file_in_the_skill_is_an_edit
    git('config', 'status.showUntrackedFiles', 'no')
    write('council/extra.md', 'extra')

    assert_problem 'changes that no commit holds', record
  end

  # Git LFS works through such a filter, which can write to the checkout's object store.
  def test_the_checkout_s_own_filters_do_not_run
    ran = File.join(@home, 'filter-ran')
    write_and_commit('.gitattributes', '*.md filter=probe')
    git('config', 'filter.probe.clean', "touch '#{ran}'; cat")
    File.utime(Time.now + 5, Time.now + 5, File.join(@checkout, 'council/SKILL.md'))

    assert_equal @first, revision(record)
    refute_path_exists ran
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

  private

  def resolve(record) = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git: 'git', home: @home)

  def revision(record) = resolve(record).first[MATCHED].values.first

  def assert_problem(text, record)
    content, notes = resolve(record)
    assert_equal [[record], {}], content.values_at('skills_used', MATCHED)
    note = notes.fetch('skill_revisions').first.fetch('problem')
    assert_includes note, text
    note
  end

  def assert_unchecked(record)
    assert_equal [{ 'skills_used' => [record], MATCHED => {} }, {}], resolve(record), record['name']
  end
end
