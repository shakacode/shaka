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

  private

  def describe(record)
    write_fake_commands(@home)
    path = File.join(@home, 'content.json')
    File.write(path, JSON.generate(description_content.merge('skills_used' => [record])))
    output, error, status = InProcessCli.run('description', 'owner/repo', '1', '--root', ROOT, '--content-file', path,
                                             env: { 'PATH' => FakeCommand.path(@home), 'HOME' => @home })
    assert_predicate status, :success?, error
    [File.read(File.join(@home, 'published.md')), JSON.parse(output)]
  end
end
