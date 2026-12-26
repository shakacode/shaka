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

  def test_losing_the_executable_bit_is_an_edit
    skip 'POSIX file modes are unavailable' if Gem.win_platform?

    write('council/run', 'run')
    File.chmod(0o755, installed('run'))
    git('config', 'core.filemode', 'true')
    both = commit_all
    assert_matches both

    File.chmod(0o644, installed('run'))
    assert_edited both
  end

  def test_an_incomplete_directory_scan_cannot_confirm_a_match
    skip 'POSIX permissions required' if Gem.win_platform?

    write('council/private/extra', 'extra')
    without_access(installed('private')) do |dir|
      skip 'This account can still read the directory' if File.readable?(dir)

      assert_edited
    end
  end

  def test_a_deleted_file_is_an_edit
    both = write_and_commit('council/notes.md', 'notes')
    assert_matches both

    FileUtils.rm(installed('notes.md'))
    assert_edited both
  end

  def test_a_link_out_of_the_skill_folder_matches_nothing
    write('shared/instructions.md', 'shared')
    FileUtils.rm(installed('SKILL.md'))
    symlink('../shared/instructions.md', installed('SKILL.md'))

    assert_edited commit_all
  end

  def test_a_committed_link_never_matches_even_when_replaced_by_a_file
    symlink('SKILL.md', installed('link.md'))
    linked = commit_all
    assert_edited linked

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

  def test_a_finder_file_is_not_an_edit
    write('council/.DS_Store', 'finder')

    assert_matches @first
  end

  def test_a_changed_line_ending_is_an_edit
    both = write_and_commit('council/run.sh', "#!/bin/sh\n")
    write('council/run.sh', "#!/bin/sh\r\n")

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

  private

  def without_access(dir)
    File.chmod(0, dir)
    yield dir
  ensure
    File.chmod(0o700, dir)
  end

  def assert_edited(commit = @first)
    assert_problem 'could not confirm one commit', record
    assert_problem 'do not match that revision', record('revision' => commit)
  end
end
