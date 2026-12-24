# frozen_string_literal: true

require_relative 'skill_revisions_support'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require_relative 'support/in_process_cli'
require 'json'

# Issue #1285: `shaka description` publishes revisions read from the installed skills, not only the agent's account.
class CliDescriptionSkillRevisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include SkillRevisionsSupport

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Skill revisions come from the installed skills.'

  def test_an_unknown_revision_is_filled_in_and_named_as_matching
    published, result = describe(record)

    assert_includes published, "| council | example/skills | #{@first} |"
    assert_includes published, "installed where this was published: council (`#{@first[0, 12]}`)."
    refute result.key?('skill_revisions')
  end

  def test_a_problem_reaches_the_agent_and_still_publishes
    published, result = describe(record('source' => 'local'))

    assert_includes published, '| council | local | UNKNOWN |'
    refute_includes published, 'Shaka matched'
    assert_equal %w[council UNKNOWN], result['skill_revisions'].first.values_at('skill', 'revision')
  end

  # The row named UNKNOWN keeps that identity, even when its commit is also another row's revision.
  def test_a_companion_result_still_finds_its_row_by_what_the_agent_supplied
    rows = [record, record('source' => 'other/skills', 'revision' => @first)]
    published, = describe(*rows, 'companion_results' => [companion('revision' => 'UNKNOWN')])

    assert_includes published, "- **Source:** example/skills\n- **Revision:** #{@first}\n"
  end

  def test_a_revision_filled_in_does_not_settle_an_ambiguous_companion_result
    write_content([record, record('source' => 'other/skills')],
                  'companion_results' => [companion('revision' => 'UNKNOWN')])
    _output, error, status = publish

    refute_predicate status, :success?
    assert_includes error, 'skill is ambiguous'
  end

  private

  def companion(changes)
    { 'skill' => 'council', 'command' => 'council 9', 'checked' => 'The plan', 'result' => 'Passed',
      'not_covered' => 'Nothing', 'commit' => 'c' * 40, 'artifacts' => [] }.merge(changes)
  end

  def describe(*records, **changes)
    write_content(records, changes)
    output, error, status = publish
    assert_predicate status, :success?, error
    [File.read(File.join(@home, 'published.md')), JSON.parse(output)]
  end

  def write_content(records, changes = {})
    content = description_content.merge('skills_used' => records, **changes)
    File.write(File.join(@home, 'content.json'), JSON.generate(content))
  end

  def publish
    write_fake_commands(@home)
    InProcessCli.run('description', 'owner/repo', '1', '--root', ROOT, '--content-file',
                     File.join(@home, 'content.json'), env: { 'PATH' => FakeCommand.path(@home), 'HOME' => @home })
  end
end
