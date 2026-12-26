# frozen_string_literal: true

require_relative 'skill_revisions_support'

# Proves the check reads a checkout as it was committed, leaves it alone, and never trusts an odd Git answer.
class InstalledSkillGitTest < Minitest::Test
  include SkillRevisionsSupport

  def test_multiple_origins_must_agree
    git('config', '--add', 'remote.origin.url', 'git@github.com:example/skills.git')
    assert_matches @first

    git('config', '--add', 'remote.origin.url', 'https://github.com/other/skills')
    assert_unchecked record
  end

  def test_discovery_stops_between_host_folders
    calls = 0
    remaining = lambda do
      calls += 1
      throw :skill_timeout, :expired if calls > 1
    end

    result = catch(:skill_timeout) { Shaka::InstalledSkill.find('absent', git: 'git', home: @home, remaining:) }
    assert_equal :expired, result
  end

  def test_an_empty_file_can_match
    assert_matches write_and_commit('council/empty', '')
  end

  def test_a_commit_replaced_on_this_machine_is_read_as_it_was_committed
    second = write_and_commit('council/SKILL.md', 'two')
    git('replace', @first, second)

    assert_matches second
    assert_problem 'do not match that revision', record('revision' => @first)
  end

  def test_a_committed_name_that_is_not_valid_text_matches_no_file_here
    write("council/bad\uFFFD", 'one')
    blob = git('hash-object', '-w', 'council/SKILL.md')
    git('update-index', '--add', '--cacheinfo', "100644,#{blob},council/bad\xFF")
    git('-c', 'user.name=T', '-c', 'user.email=t@example.com', 'commit', '-qm', 'Bad name')

    assert_problem 'do not match that revision', record('revision' => git('rev-parse', 'HEAD'))
  end

  # Git LFS works through such a filter, which can write to the checkout's object store.
  def test_the_checkout_s_own_filters_do_not_run
    ran = File.join(@home, 'filter-ran')
    write_and_commit('.gitattributes', '*.md filter=probe')
    git('config', 'filter.probe.clean', "touch '#{ran}'; cat")
    File.utime(Time.now + 5, Time.now + 5, installed('SKILL.md'))

    assert_matches @first
    refute_path_exists ran
  end

  def test_a_partial_clone_is_not_read_because_its_history_may_need_a_download
    git('config', 'remote.origin.promisor', 'true')

    assert_unchecked record
  end

  def test_a_failed_or_unexpected_git_answer_is_never_a_match
    skip 'The stand-in for Git is a shell script' if Gem.win_platform?

    ['exit 1', %q(git "$@"; printf 'warning\0')].each do |answer|
      assert_problem 'do not match that revision', record('revision' => @first), git: stand_in('ls-tree', answer)
    end
  end

  private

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
