# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/changed_tests'
require_relative 'support/git_template_fixture'

module GitTemplateFixtureTestSupport
  private

  def write_script_dir(base, name, mode)
    path = File.join(base, name)
    FileUtils.mkdir_p(path)
    script = File.join(path, 'script')
    File.write(script, "#!/bin/sh\n")
    File.chmod(mode, script)
    path
  end

  def build_remote_pair(key)
    GitTemplateFixture.fetch(key) do |dir|
      remote = File.join(dir, 'remote.git')
      repo = File.join(dir, 'repo')
      run_git(dir, 'init', '--bare', '-q', remote)
      run_git(remote, 'symbolic-ref', 'HEAD', 'refs/heads/main')
      run_git(dir, 'init', '-q', '-b', 'main', repo)
      run_git(repo, 'remote', 'add', 'origin', remote)
      commit_and_push(repo, 'README.md', "base\n")
    end
  end

  def commit_and_push(repo, filename, body)
    File.write(File.join(repo, filename), body)
    run_git(repo, 'add', filename)
    run_git(repo, '-c', 'user.name=T', '-c', 'user.email=t@e', 'commit', '-qm', filename)
    run_git(repo, 'push', '-qu', 'origin', 'main')
  end

  def materialize_pair(template, base)
    repo = GitTemplateFixture.copy(File.join(template, 'repo'), File.join(base, 'repo'))
    remote = GitTemplateFixture.copy(File.join(template, 'remote.git'), File.join(base, 'remote.git'))
    GitTemplateFixture.rewrite_git_config(repo, { File.join(template, 'remote.git') => remote })
    [repo, remote]
  end

  def run_git(dir, *)
    output, status = Open3.capture2e('git', '-C', dir, *)
    assert_predicate status, :success?, output
    output
  end
end

class GitTemplateFixtureTest < Minitest::Test
  include GitTemplateFixtureTestSupport

  def test_fetch_builds_once_per_key
    builds = 0
    key = [:git_template_test_fetch, object_id]
    first = GitTemplateFixture.fetch(key) do |dir|
      builds += 1
      File.write(File.join(dir, 'marker'), 'ok')
    end
    second = GitTemplateFixture.fetch(key) { builds += 1 }
    assert_equal [first, 1], [second, builds]
  end

  def test_fetch_discards_failed_builds
    key = [:git_template_test_failed, object_id]
    assert_raises(RuntimeError) { GitTemplateFixture.fetch(key) { raise 'boom' } }
    recovered = GitTemplateFixture.fetch(key) { |dir| File.write(File.join(dir, 'ok'), 'yes') }
    assert_equal 'yes', File.read(File.join(recovered, 'ok'))
  end

  def test_copies_stay_isolated_and_rewrite_git_config_safely
    template = build_remote_pair([:git_template_test_isolation, object_id])
    Dir.mktmpdir('git-template-isolation') do |work|
      first_repo, = materialize_pair(template, File.join(work, 'first'))
      second_repo, second_remote = materialize_pair(template, File.join(work, 'second'))
      commit_and_push(first_repo, 'extra.txt', 'mutated')

      assert_empty run_git(second_repo, 'status', '--porcelain')
      refute_equal GitTemplateFixture.head_sha(first_repo), GitTemplateFixture.head_sha(second_repo)
      assert_equal second_remote, run_git(second_repo, 'config', 'remote.origin.url').strip
    end
  end

  def test_rewrite_git_config_handles_regex_special_paths_and_refuses_missing_paths
    Dir.mktmpdir('git-template-rewrite') do |dir|
      FileUtils.mkdir_p(File.join(dir, '.git'))
      File.write(File.join(dir, '.git/config'), "[remote \"origin\"]\n\turl = /tpl/remote.git\n")
      target = File.join(dir, 'path\\1$&+remote.git')

      GitTemplateFixture.rewrite_git_config(dir, { '/tpl/remote.git' => target })
      assert_includes File.read(File.join(dir, '.git/config')), "url = #{target}\n"
      assert_raises(ArgumentError) { GitTemplateFixture.rewrite_git_config(dir, { '/absent/path' => target }) }
    end
  end

  def test_initial_commit_keys_by_file_modes_and_reads_detached_head
    Dir.mktmpdir('git-template-initial') do |dir|
      first = write_script_dir(dir, 'first', 0o644)
      second = write_script_dir(dir, 'second', 0o755)

      [first, second].each { |path| GitTemplateFixture.initial_commit(path) }
      refute_equal GitTemplateFixture.head_sha(first), GitTemplateFixture.head_sha(second)
      assert_empty run_git(first, 'status', '--porcelain')
      run_git(first, 'checkout', '-q', '--detach', 'HEAD')
      assert_equal run_git(first, 'rev-parse', 'HEAD').strip, GitTemplateFixture.head_sha(first)
    end
  end

  def test_copy_and_initial_commit_refuse_preexisting_targets
    Dir.mktmpdir('git-template-guards') do |dir|
      src = File.join(dir, 'src')
      dst = File.join(dir, 'dst')
      FileUtils.mkdir_p([src, dst, File.join(dst, '.git')])
      assert_raises(ArgumentError) { GitTemplateFixture.copy(src, dst) }
      assert_raises(ArgumentError) { GitTemplateFixture.initial_commit(dst) }
    end
  end

  def test_changed_tests_reaches_shared_fixture_callers
    selected = ChangedTests.new(File.expand_path('..', __dir__)).tests_for([%w[M test/support/git_template_fixture.rb]])
    %w[test/git_template_fixture_test.rb test/install_scenarios_test.rb test/release_preflight_test.rb
       test/cli_description_timings_test.rb test/private_delivery_test.rb].each do |file|
      assert_includes selected, file
    end
  end
end
