# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/publication/publication'

# A home whose coding agents load the council skill through links into a Git checkout.
module SkillRevisionsSupport
  MATCHED = Shaka::SkillRevisions::MATCHED
  FOUND = Shaka::SkillRevisions::FOUND

  def setup
    @home = File.realpath(Dir.mktmpdir)
    @checkout = File.join(@home, 'tools/skills')
    git('init', '-q', '.')
    git('remote', 'add', 'origin', 'https://github.com/example/skills.git')
    @first = write_and_commit('council/SKILL.md', 'one')
    link('.agents/skills')
  end

  def teardown = FileUtils.rm_rf(@home)

  private

  def record(changes = {})
    { 'name' => 'council', 'source' => 'example/skills', 'revision' => @first, 'phase' => 'review',
      'contribution' => 'Reviewed the plan', 'evidence' => 'agent-reported', 'corroboration' => nil }.merge(changes)
  end

  def resolve(record, git: 'git')
    content, notes = Shaka::SkillRevisions.resolve({ 'skills_used' => [record] }, git:, home: @home)
    assert_equal [record], content['skills_used'], 'the agent record changed'
    [content[MATCHED], notes.fetch('skill_revisions', [])]
  end

  # The revisions read for a record that reports none.
  def found(changes = {})
    records = [record({ 'revision' => 'UNKNOWN' }.merge(changes))]
    Shaka::SkillRevisions.resolve({ 'skills_used' => records }, git: 'git', home: @home).first.fetch(FOUND)
  end

  # Records the checked-out commit as the remote's, as a push would.
  def push = git('update-ref', 'refs/remotes/origin/main', 'HEAD')

  def assert_matches(revision)
    assert_equal [[['council', 'example/skills', revision]], []], resolve(record('revision' => revision)), revision
  end

  def assert_problem(text, record, **)
    matched, notes = resolve(record, **)
    assert_equal [[], 1], [matched, notes.size]
    assert_includes notes.first['problem'], text
    notes.first
  end

  def assert_unchecked(record, **) = assert_equal([[], []], resolve(record, **), record['name'])

  def link(folder, checkout = @checkout)
    FileUtils.mkdir_p(File.join(@home, folder))
    symlink(File.join(checkout, 'council'), File.join(@home, folder, 'council'))
  end

  def symlink(target, path)
    File.symlink(target, path)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip 'Real symlink creation is unavailable'
  end

  def installed(path) = File.join(@checkout, 'council', path)

  def write(path, text)
    file = File.join(@checkout, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.binwrite(file, text)
  end

  def write_and_commit(path, text)
    write(path, text)
    commit_all
  end

  def commit_all
    git('add', '.')
    git('-c', 'user.name=T', '-c', 'user.email=t@example.com', 'commit', '-qm', 'Change')
    git('rev-parse', 'HEAD')
  end

  def git(*)
    FileUtils.mkdir_p(@checkout)
    output, error, status = Open3.capture3('git', '-C', @checkout, *)
    raise error unless status.success?

    output.strip
  end
end
