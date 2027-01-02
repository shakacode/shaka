# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Covers which installed copy supplies a revision; cli_description_skill_revisions_test.rb covers publication.
class InstalledRevisionsTest < Minitest::Test
  include SkillRevisionsSupport

  # Answers GitHub's comparison of a commit with the default branch.
  FakeGitHub = Struct.new(:paths) do
    def api(path) = { 'status' => 'behind' }.tap { paths << path }
  end

  def test_the_named_source_is_asked_about_the_installed_commit
    assert_equal [{ 'name' => 'council', 'source' => 'Example/skills/council', 'revision' => @first[0, 12] }],
                 read('source' => 'Example/skills/council')
    assert_equal ["repos/example/skills/compare/HEAD...#{@first}?per_page=1"], @github.paths
  end

  def test_a_second_copy_that_may_be_the_one_used_leaves_it_unresolved
    second = File.join(@home, 'tools/second')
    FileUtils.cp_r(@checkout, second)
    link('.claude/skills', second)
    assert_equal @first[0, 12], read.first['revision']

    File.write(File.join(second, 'council/SKILL.md'), 'edited')
    assert_problem 'local edits'
    FileUtils.rm_rf(File.join(second, '.git'))
    assert_problem 'no Git checkout'
  end

  def test_another_source_is_reported_without_naming_it_and_an_absent_skill_is_not
    assert_problem 'different repository', 'source' => 'other/skills'
    refute_includes read('source' => 'other/skills').to_s, 'example/skills'
    assert_empty read('name' => 'missing')
  end

  private

  # The revision or problem found for a use the agent reported without a revision.
  def read(changes = {})
    @github = FakeGitHub.new([])
    records = [record({ 'revision' => 'UNKNOWN' }.merge(changes))]
    content, notes = Shaka::InstalledRevisions.resolve({ 'skills_used' => records }, nil, git: 'git', github: @github,
                                                                                          home: @home)
    content.fetch(FOUND, []) + notes.fetch('skill_revisions_unresolved', [])
  end

  def assert_problem(text, changes = {})
    assert_includes read(changes).first['problem'], text
    assert_empty @github.paths
  end
end
