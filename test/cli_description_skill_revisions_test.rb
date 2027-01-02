# frozen_string_literal: true

require_relative 'skill_revisions_support'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require_relative 'support/in_process_cli'
require 'json'

# Publishes a description whose skill records are checked against a fixture home.
module CliSkillDescriptions
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include SkillRevisionsSupport

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Skill revisions are checked against the installed skills.'

  private

  def stall_git
    FakeCommand.write(@home, 'git', <<~SH, interpreter: '/bin/sh')
      if [ "$3" = config ]; then
        echo stalled >> "$HOME/stalls"
        exec sleep 10
      fi
      PATH="${PATH#*:}" exec git "$@"
    SH
  end

  def fake_gh
    super.sub("'body' => ''", "'body' => 'x' * #{@existing.to_s.size}")
  end

  def describe(*records)
    write_fake_commands(@home)
    path = File.join(@home, 'content.json')
    File.write(path, JSON.generate(description_content.merge('skills_used' => records)))
    output, error, status = InProcessCli.run('description', 'owner/repo', '1', '--root', ROOT, '--content-file', path,
                                             env: { 'PATH' => FakeCommand.path(@home), 'HOME' => @home })
    assert_predicate status, :success?, error
    [File.read(File.join(@home, 'published.md')), JSON.parse(output)]
  end
end

# Issue #1285: `shaka description` checks revisions against the installed skills, not only the agent's account.
class CliDescriptionSkillRevisionsTest < Minitest::Test
  include CliSkillDescriptions

  # A preview can load this renderer under an older CLI that never calls SkillRevisions.resolve.
  def test_the_renderer_does_not_accept_matches_from_json
    input = description_content.merge('skills_used' => [record],
                                      'skill_revisions_matched' => [%w[council
                                                                       forged abcdef0]])

    refute_includes Shaka::Publication.description(input), 'Shaka matched'
  end

  def test_a_matching_revision_is_named_under_the_table
    published, result = describe(record('revision' => @first))

    assert_includes published, 'local revision'
    assert_includes published, "<code>council</code> from <code>example&#47;skills</code> (<code>#{@first}</code>)."
    refute result.key?('skill_revisions')
  end

  def test_a_match_that_would_overflow_the_description_leaves_the_table_and_existing_text
    row = record('revision' => @first)
    initial, = describe(row)
    @existing = 'x' * (65_536 - initial.length - 10)
    published, = describe(row)

    marker = "\n<!-- shaka:rendering-preview #{'c' * 40} -->\n"
    assert_operator (published + marker).length, :<=, 65_536
    assert_includes published, @existing
    assert_includes published, "| council | example/skills | #{@first} |"
    refute_includes published, 'Shaka matched'
  end

  def test_a_match_names_its_source_when_two_rows_share_a_revision
    published, result = describe(record('revision' => @first), record('revision' => @first, 'source' => 'other/skills'))

    assert_equal 1, published.scan(%r{council</code> from \S+ \(}).size
    assert_equal(['other/skills'], result['skill_revisions'].map { |note| note['source'] })
  end

  def test_a_source_the_table_escapes_publishes_with_a_match_too
    published, = describe(record('revision' => @first, 'source' => 'example/skills/<folder>'))

    assert_includes published, "<code>example&#47;skills</code> (<code>#{@first}</code>)."
    refute_includes published, 'skills&#47;&#60;folder'
  end

  def test_punctuation_in_one_source_cannot_change_how_the_next_match_renders
    first = record('source' => 'example/skills/a`', 'contribution' => 'one`', 'revision' => @first)
    second = record('source' => 'example/skills/`\n`', 'revision' => @first)
    published, = describe(first, second)

    assert_equal 1, published.scan('<code>example&#47;skills</code>').size
  end

  def test_stalled_git_calls_share_one_budget_and_leave_the_reported_rows
    skip 'The Git stand-in uses a POSIX shell' if Gem.win_platform?

    stall_git
    rows = [@first, @first[0, 12], 'UNKNOWN'].map { |revision| record('revision' => revision) }
    published, result = describe(*rows)

    assert_equal "stalled\n", File.read(File.join(@home, 'stalls'))
    rows.each { |row| assert_includes published, "| council | example/skills | #{row['revision']} |" }
    refute result.key?('skill_revisions')
  end

  def test_a_withheld_revision_is_not_reported_as_a_mismatch
    published, result = describe(record('revision' => 'WITHHELD'))

    assert_includes published, '| council | example/skills | WITHHELD |'
    refute result.key?('skill_revisions')
  end

  def test_unknown_does_not_hide_the_next_match
    published, result = describe(record('revision' => 'UNKNOWN', 'source' => 'other/skills'), record)

    assert_includes published, '| council | other/skills | UNKNOWN |'
    assert_includes published, "<code>example&#47;skills</code> (<code>#{@first}</code>)."
    refute result.key?('skill_revisions')
  end

  def test_a_problem_reaches_the_agent_and_still_publishes
    published, result = describe(record('source' => 'local', 'revision' => 'f' * 40))

    assert_includes published, "| council | local | #{'f' * 40} |"
    refute_includes published, 'Shaka matched'
    assert_includes result['skill_revisions'].first['problem'], 'different repository'
  end
end

# Issue #1797: a revision the agent did not report is read from the installed copy of the source it named.
class CliDescriptionFoundRevisionsTest < Minitest::Test
  include CliSkillDescriptions

  def test_an_unknown_revision_is_filled_from_the_installed_copy_and_labelled
    push
    published, = describe(record('revision' => 'UNKNOWN'))

    assert_includes published, "| council | example/skills | #{@first[0, 12]} (installed) |"
    assert_includes published, Shaka::SkillsUsed::INSTALLED_NOTE
  end

  def test_an_unnamed_source_does_not_start_git
    skip 'The Git stand-in uses a POSIX shell' if Gem.win_platform?

    stall_git
    describe(record('source' => 'UNKNOWN', 'revision' => 'UNKNOWN'))

    refute_path_exists File.join(@home, 'stalls')
  end

  def test_a_source_the_table_escapes_still_gets_its_revision
    push
    published, = describe(record('source' => 'example/skills/<folder>', 'revision' => 'UNKNOWN'))

    assert_includes published, "| #{@first[0, 12]} (installed) |"
  end

  def test_an_unpushed_commit_is_not_disclosed
    published, = describe(record('revision' => 'UNKNOWN'))

    assert_includes published, '| council | example/skills | UNKNOWN |'
    refute_includes published, @first[0, 7]
  end

  def test_a_found_revision_that_would_overflow_the_description_is_left_out
    push
    row = record('revision' => 'UNKNOWN')
    initial, = describe(row)
    @existing = 'x' * (65_536 - initial.length - 10)

    assert_includes describe(row).first, '| council | example/skills | UNKNOWN |'
  end
end
