# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Proves a commit matches only the skill files on disk, and that reading a checkout leaves it alone.
class InstalledSkillTest < Minitest::Test
  include SkillRevisionsSupport

  # Git status reports none of these.
  def test_an_edit_git_does_not_show_is_still_an_edit
    write('council/SKILL.md', 'edited')
    git('update-index', '--assume-unchanged', 'council/SKILL.md')
    assert_edited

    write('council/SKILL.md', 'one')
    assert_matches @first
    write('.git/info/exclude', 'extra.md')
    write('council/extra.md', 'extra')
    assert_edited
  end

  def test_a_deleted_file_is_an_edit
    both = write_and_commit('council/notes.md', 'notes')
    assert_matches both

    FileUtils.rm(installed('notes.md'))
    assert_edited both
  end

  def test_a_file_in_place_of_a_link_is_an_edit
    symlink('SKILL.md', installed('link.md'))
    linked = commit_all
    assert_matches linked

    FileUtils.rm(installed('link.md'))
    write('council/link.md', 'SKILL.md')
    assert_edited linked
  end

  def test_a_link_in_place_of_a_file_is_an_edit
    file = write_and_commit('council/link.md', 'SKILL.md')
    FileUtils.rm(installed('link.md'))
    symlink('SKILL.md', installed('link.md'))

    assert_edited file
  end

  def test_a_pipe_in_place_of_a_file_does_not_stall_the_check
    skip 'Named pipes are unavailable' if Gem.win_platform?

    both = write_and_commit('council/notes.md', 'notes')
    FileUtils.rm(installed('notes.md'))
    File.mkfifo(installed('notes.md'))

    Timeout.timeout(20) { assert_edited both }
  end

  def test_finder_files_and_windows_line_endings_are_not_edits
    both = write_and_commit('council/notes.md', "a\nb\n")
    write('council/notes.md', "a\r\nb\r\n")
    write('council/.DS_Store', 'finder')

    assert_matches both
  end

  def test_a_changed_line_ending_in_a_binary_file_is_an_edit
    both = write_and_commit('council/icon.bin', "\0a\n")
    write('council/icon.bin', "\0a\r\n")

    assert_edited both
  end

  def test_a_space_dropped_from_the_end_of_a_file_name_is_an_edit
    skip 'Windows drops the space itself' if Gem.win_platform?

    spaced = write_and_commit('council/notes ', 'notes')
    assert_matches spaced

    FileUtils.mv(installed('notes '), installed('notes'))
    assert_edited spaced
  end

  def test_a_very_large_file_is_not_read
    large = Shaka::InstalledSkill::LARGEST + 1
    both = write_and_commit('council/large.md', 'a' * large)

    assert_edited both
  end

  def test_a_file_name_that_is_not_valid_text_matches_nothing
    File.write(installed("bad\xFF"), 'extra')

    assert_edited
  rescue Errno::EILSEQ, Errno::EINVAL
    skip 'This file system refuses such a name'
  end

  # Git LFS works through such a filter, which can write to the checkout's object store.
  def test_the_checkout_s_own_filters_do_not_run
    ran = File.join(@home, 'filter-ran')
    write_and_commit('.gitattributes', '*.md filter=probe')
    git('config', 'filter.probe.clean', "touch '#{ran}'; cat")
    File.utime(Time.now + 5, Time.now + 5, installed('SKILL.md'))

    assert_equal @first, suggested
    refute_path_exists ran
  end

  def test_a_partial_clone_is_not_read_because_its_history_may_need_a_download
    git('config', 'remote.origin.promisor', 'true')

    assert_unchecked record
  end

  def test_a_failed_or_unexpected_git_answer_is_never_a_match
    skip 'The stand-in for Git is a shell script' if Gem.win_platform?

    ['exit 1', %q(git "$@"; printf 'warning\0')].each do |answer|
      assert_problem 'missing or differs', record('revision' => @first), git: stand_in('ls-tree', answer)
    end
    assert_problem 'no single commit', record, git: stand_in('log', 'echo "Good signature"; git "$@"')
  end

  private

  def assert_edited(commit = @first)
    assert_problem 'no single commit', record
    assert_problem 'missing or differs', record('revision' => commit)
  end

  # The real Git, except that one command gives another answer.
  def stand_in(command, answer)
    path = File.join(@home, 'git-stand-in')
    File.write(path, <<~SH)
      #!/bin/sh
      [ "$3" = #{command} ] || exec git "$@"
      #{answer}
    SH
    File.chmod(0o755, path)
    path
  end
end
