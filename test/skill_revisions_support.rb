# frozen_string_literal: true

require_relative 'test_helper'

# A home whose coding agents load the council skill through links into a Git checkout.
module SkillRevisionsSupport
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
    { 'name' => 'council', 'source' => 'example/skills', 'revision' => 'UNKNOWN', 'phase' => 'review',
      'contribution' => 'Reviewed the plan', 'evidence' => 'agent-reported', 'corroboration' => nil }.merge(changes)
  end

  def link(folder, checkout = @checkout)
    FileUtils.mkdir_p(File.join(@home, folder))
    File.symlink(File.join(checkout, 'council'), File.join(@home, folder, 'council'))
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip 'Real symlink creation is unavailable'
  end

  def write(path, text)
    file = File.join(@checkout, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, text)
  end

  def write_and_commit(path, text)
    write(path, text)
    git('add', '.')
    git('-c', 'user.name=T', '-c', 'user.email=t@example.com', 'commit', '-qm', text)
    git('rev-parse', 'HEAD')
  end

  def git(*)
    FileUtils.mkdir_p(@checkout)
    output, error, status = Open3.capture3('git', '-C', @checkout, *)
    raise error unless status.success?

    output.strip
  end
end
