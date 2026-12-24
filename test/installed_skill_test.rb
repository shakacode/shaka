# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Proves a commit matches only the skill files on disk, and that reading a checkout leaves it alone.
class InstalledSkillTest < Minitest::Test
  include SkillRevisionsSupport

  # Git reports none of these as changes to the skill.
  def test_an_edit_git_does_not_show_matches_no_commit
    write('council/SKILL.md', 'edited')
    git('update-index', '--assume-unchanged', 'council/SKILL.md')
    assert_unmatched

    write('council/SKILL.md', 'one')
    assert_equal @first, revision(record)
    write('.git/info/exclude', 'extra.md')
    write('council/extra.md', 'extra')
    assert_unmatched
  end

  def test_a_deleted_file_matches_no_commit
    both = write_and_commit('council/notes.md', 'notes')
    assert_equal both, revision(record)

    FileUtils.rm(File.join(@checkout, 'council/notes.md'))
    assert_problem 'missing or differs', record('revision' => both)
  end

  def test_finder_files_and_windows_line_endings_are_not_edits
    crlf = write_and_commit('council/notes.md', "a\nb\n")
    File.binwrite(File.join(@checkout, 'council/notes.md'), "a\r\nb\r\n")
    write('council/.DS_Store', 'finder')

    assert_equal crlf, revision(record)
  end

  # An UNKNOWN revision may be the agent keeping a private commit off the PR.
  def test_a_commit_only_this_machine_has_is_never_filled_in
    local = write_and_commit('council/SKILL.md', 'private', pushed: false)

    refute_includes assert_problem('no commit on an origin branch', record), local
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

  def test_a_partial_clone_is_not_read_because_its_history_may_need_a_download
    git('config', 'remote.origin.promisor', 'true')

    assert_unchecked record
  end

  def test_git_failing_partway_or_answering_with_more_than_a_commit_matches_nothing
    skip 'The stand-in for Git is a shell script' if Gem.win_platform?

    { 'ls-tree' => 'exit 1', 'log' => 'echo "Good signature"; echo "$REAL"' }.each do |command, answer|
      content, notes = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git: stand_in(command, answer),
                                                                                    home: @home)

      assert_equal [{}, 1], [content[MATCHED], notes['skill_revisions'].size], command
    end
  end

  private

  # The real Git, except that one command gives another answer.
  def stand_in(command, answer)
    path = File.join(@home, 'git-stand-in')
    File.write(path, <<~SH)
      #!/bin/sh
      REAL=$(git "$@")
      [ "$3" = #{command} ] && { #{answer}; exit; }
      echo "$REAL"
    SH
    File.chmod(0o755, path)
    path
  end
end
