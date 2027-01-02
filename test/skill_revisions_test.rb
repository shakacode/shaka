# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Covers which records are checked; installed_skill_test.rb covers reading the files, and
# cli_description_skill_revisions_test.rb covers publication.
class SkillRevisionsTest < Minitest::Test
  include SkillRevisionsSupport

  def test_a_supplied_commit_matches_when_it_holds_the_installed_files
    head = write_and_commit('other/SKILL.md', 'unrelated')

    [@first, head, head[0, 8]].each { |revision| assert_matches revision }
  end

  def test_a_supplied_revision_with_other_files_or_no_commit_is_a_problem
    write_and_commit('council/SKILL.md', 'two')

    [@first, git('rev-parse', 'HEAD^{tree}'), 'f' * 40, 'main', 'HEAD', '1.3.1', '--all'].each do |revision|
      assert_problem 'do not match that revision', record('revision' => revision)
    end
  end

  def test_a_branch_named_like_a_commit_is_not_one
    name = @first.start_with?('abcdef0') ? 'abcdef1' : 'abcdef0'
    git('branch', name)

    assert_problem 'do not match that revision', record('revision' => name)
    assert_matches @first[0, 7].upcase
  end

  def test_a_different_source_is_reported_without_naming_the_installed_repository
    ['local', 'UNKNOWN', 'other/skills'].each do |source|
      note = assert_problem('different repository', record('source' => source))
      refute_includes note.to_s, 'example/skills'
    end
  end

  def test_a_source_may_be_a_github_link_a_folder_or_another_case
    ['https://github.com/example/skills', 'example/skills/council', 'Example/Skills'].each do |source|
      assert_equal resolve(record), resolve(record('source' => source)), source
    end
  end

  def test_a_skill_without_a_github_checkout_is_not_checked
    FileUtils.mkdir_p(File.join(@home, '.claude/skills/copied'))
    File.write(File.join(@home, '.claude/skills/copied/SKILL.md'), 'copied')

    ['copied', 'missing', 'Undisclosed private skill', '../skills/council', '.'].each do |name|
      assert_unchecked record('name' => name)
    end
    git('remote', 'set-url', 'origin', 'https://gitlab.com/example/skills.git')
    assert_unchecked record
  end

  def test_either_installed_copy_can_match
    FileUtils.cp_r(@checkout, File.join(@home, 'tools/second'))
    link('.claude/skills', File.join(@home, 'tools/second'))
    second = write_and_commit('council/SKILL.md', 'two')

    [@first, second].each { |revision| assert_matches revision }
  end

  def test_an_unknown_revision_is_read_from_the_installed_copy_of_the_named_source
    push
    expected = [{ 'name' => 'council', 'source' => 'Example/skills', 'revision' => @first[0, 12] }]

    assert_equal expected, found('source' => 'Example/skills')
    assert_equal expected, found('source' => 'Example/skills', 'revision' => 'f00 (installed)'), 'a copied label'
    assert_equal [], found('source' => 'other/skills')
    assert_equal [], found('revision' => 'WITHHELD')
  end

  def test_a_commit_origin_does_not_hold_is_not_read
    git('update-ref', 'refs/remotes/private/main', 'HEAD')

    assert_equal [], found
  end

  def test_a_second_copy_that_may_be_the_one_used_leaves_it_unknown
    push
    second = File.join(@home, 'tools/second')
    FileUtils.cp_r(@checkout, second)
    link('.claude/skills', second)
    assert_equal 1, found.size

    File.write(File.join(second, 'council/SKILL.md'), 'edited')
    assert_equal [], found
    FileUtils.rm_rf(File.join(second, '.git'))
    assert_equal [], found
  end

  def test_nothing_is_checked_for_shaka_or_without_a_safe_git
    assert_unchecked record('name' => 'shaka', 'source' => 'ShakaCode/shaka')
    assert_unchecked record, git: nil
  end

  def test_a_match_supplied_in_the_content_is_discarded
    content, = Shaka::SkillRevisions.resolve({ MATCHED => [%w[council forged]] }, git: 'git', home: @home)

    assert_equal({ MATCHED => [], FOUND => [] }, content)
  end
end
