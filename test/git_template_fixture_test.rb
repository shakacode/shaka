# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'install_scenario_support'
require_relative 'release_preflight_helpers'
require_relative 'support/release_publish_fixture'
require_relative '../.github/windows/session'
require_relative '../.github/windows/suite_pool'
require_relative 'support/changed_tests'
require_relative 'support/git_template_fixture'

module GitTemplateFixtureTestSupport
  private

  def write_file_dir(base, name, body, mode: 0o644)
    path = File.join(base, name)
    FileUtils.mkdir_p(path)
    file = File.join(path, 'script')
    File.write(file, body)
    File.chmod(mode, file)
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

  def assert_rewritten_git_config(dir, template_remote, target)
    repo = File.join(dir, "repo-#{target.hash.abs}")
    run_git(dir, 'init', '-q', repo)
    run_git(repo, 'remote', 'add', 'origin', template_remote)
    run_git(repo, 'config', "url.#{template_remote}.insteadOf", 'https://example.com/shaka.git')
    GitTemplateFixture.rewrite_git_config(repo, { template_remote => target })
    assert_equal target, run_git(repo, 'config', 'remote.origin.url').strip
    assert_includes run_git(repo, 'config', '--get-regexp', '^url\.'), "url.#{target}.insteadof"
  end

  def assert_rewritten_push(dir, tpl_dir, dst_dir)
    tpl = File.join(dir, tpl_dir, 'remote.git')
    dst = File.join(dir, dst_dir, 'remote.git')
    repo = setup_special_pair(dir, tpl_dir, dst_dir, tpl, dst)
    base_sha = remote_main_sha(tpl)
    commit_and_push(repo, 'extra.txt', 'pushed')
    assert_equal [dst, base_sha], [run_git(repo, 'config', 'remote.origin.url').strip, remote_main_sha(tpl)]
    assert_includes run_git(repo, 'config', '--get-regexp', '^url\.'), "url.#{dst}.insteadof"
    assert_equal GitTemplateFixture.head_sha(repo), remote_main_sha(dst)
  end

  def setup_special_pair(dir, tpl_dir, dst_dir, template_remote, target_remote)
    source = File.join(dir, tpl_dir, 'repo')
    FileUtils.mkdir_p([File.dirname(template_remote), File.dirname(target_remote)])
    run_git(dir, 'init', '--bare', '-q', template_remote)
    run_git(dir, 'init', '-q', '-b', 'main', source)
    configure_special_source(source, template_remote)
    GitTemplateFixture.copy(template_remote, target_remote)
    repo = GitTemplateFixture.copy(source, File.join(dir, dst_dir, 'repo'))
    GitTemplateFixture.rewrite_git_config(repo, { template_remote => target_remote })
    repo
  end

  def configure_special_source(source, template_remote)
    run_git(source, 'remote', 'add', 'origin', template_remote)
    run_git(source, 'config', "url.#{template_remote}.insteadOf", 'https://example.invalid/repo.git')
    commit_and_push(source, 'README.md', "base\n")
  end

  def assert_isolated_remotes(first_pair, second_pair, template_remote, base_sha)
    first_repo, first_remote = first_pair
    second_repo, second_remote = second_pair
    assert_equal [base_sha, base_sha], [remote_main_sha(second_remote), remote_main_sha(template_remote)]
    assert_equal GitTemplateFixture.head_sha(first_repo), remote_main_sha(first_remote)
    assert_equal second_remote, run_git(second_repo, 'config', 'remote.origin.url').strip
  end

  def remote_main_sha(remote) = run_git(remote, 'rev-parse', 'refs/heads/main').strip

  def run_git(dir, *)
    output, status = Open3.capture2e('git', '-C', dir, *)
    assert_predicate status, :success?, output
    output
  end

  def worker_template_dir
    script = "require_relative 'test/support/git_template_fixture'; " \
             'puts GitTemplateFixture.fetch(:worker_isolation) { |d| File.write(File.join(d, "ok"), "1") }'
    output, status = Open3.capture2e(RbConfig.ruby, '-e', script, chdir: File.expand_path('..', __dir__))
    assert_predicate status, :success?, output
    output.strip
  end
end

class GitTemplateFixtureTest < Minitest::Test
  include GitTemplateFixtureTestSupport

  def test_fetch_builds_once_per_key
    builds = 0
    key = [:git_template_test_fetch, object_id]
    first = GitTemplateFixture.fetch(key) { |dir| (builds += 1) && File.write(File.join(dir, 'm'), 'ok') }
    assert_equal [first, 1], [GitTemplateFixture.fetch(key) { builds += 1 }, builds]
  end

  def test_fetch_discards_failed_builds
    key = [:git_template_test_failed, object_id]
    assert_raises(RuntimeError) { GitTemplateFixture.fetch(key) { raise 'boom' } }
    recovered = GitTemplateFixture.fetch(key) { |dir| File.write(File.join(dir, 'ok'), 'yes') }
    assert_equal 'yes', File.read(File.join(recovered, 'ok'))
  end

  def test_copies_isolate_both_sibling_and_template_remotes
    template = build_remote_pair([:git_template_test_isolation, object_id])
    template_remote = File.join(template, 'remote.git')
    base_sha = remote_main_sha(template_remote)
    Dir.mktmpdir('git-template-isolation') do |work|
      first_pair = materialize_pair(template, File.join(work, 'first'))
      second_pair = materialize_pair(template, File.join(work, 'second'))
      commit_and_push(first_pair.first, 'extra.txt', 'mutated')
      assert_isolated_remotes(first_pair, second_pair, template_remote, base_sha)
    end
  end

  def test_rewrite_git_config_handles_non_ascii_and_special_paths_for_git
    Dir.mktmpdir('git-template-rewrite') do |dir|
      template_remote = File.join(dir, 'café-tpl', 'remote.git')
      [File.join(dir, 'café', 'remote.git'), File.join(dir, 'path\\1$&+remote.git')].each do |target|
        assert_rewritten_git_config(dir, template_remote, target)
      end
    end
  end

  def test_posix_special_chars_in_template_and_target_push_to_target_remote
    skip 'Backslashes and tabs are not valid POSIX-style path tests on Windows' if WINDOWS

    Dir.mktmpdir('git-template-special') do |dir|
      [['qa\\tpl', 'qa\\dst'], ["qa\ttpl", "qa\tdst"]].each do |tpl_dir, dst_dir|
        assert_rewritten_push(dir, tpl_dir, dst_dir)
      end
    end
  end

  def test_rewrite_git_config_refuses_missing_paths
    Dir.mktmpdir('git-template-missing') do |dir|
      FileUtils.mkdir_p(File.join(dir, '.git'))
      File.write(File.join(dir, '.git/config'), "[remote \"origin\"]\n\turl = /tpl/remote.git\n")
      assert_raises(ArgumentError) { GitTemplateFixture.rewrite_git_config(dir, { '/absent/path' => '/x' }) }
    end
  end

  def test_initial_commit_keys_by_contents_and_reads_detached_head
    Dir.mktmpdir('git-template-initial') do |dir|
      first = write_file_dir(dir, 'first', "#!/bin/sh\necho one\n")
      second = write_file_dir(dir, 'second', "#!/bin/sh\necho two\n")

      [first, second].each { |path| GitTemplateFixture.initial_commit(path) }
      refute_equal GitTemplateFixture.head_sha(first), GitTemplateFixture.head_sha(second)
      assert_empty run_git(first, 'status', '--porcelain')
      run_git(first, 'checkout', '-q', '--detach', 'HEAD')
      assert_equal run_git(first, 'rev-parse', 'HEAD').strip, GitTemplateFixture.head_sha(first)
    end
  end

  def test_initial_commit_keys_by_executable_mode_on_posix
    skip 'Windows Git does not track POSIX executable mode bits' if WINDOWS

    Dir.mktmpdir('git-template-modes') do |dir|
      plain = write_file_dir(dir, 'plain', "#!/bin/sh\n", mode: 0o644)
      executable = write_file_dir(dir, 'exec', "#!/bin/sh\n", mode: 0o755)
      [plain, executable].each { |path| GitTemplateFixture.initial_commit(path) }
      refute_equal GitTemplateFixture.head_sha(plain), GitTemplateFixture.head_sha(executable)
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

  def test_separate_worker_processes_use_distinct_cleaned_roots
    first, second = Array.new(2) { worker_template_dir }
    refute_equal first, second
    [first, second].each { |path| refute_path_exists path }
  end

  def test_changed_tests_reaches_shared_fixture_callers
    selector = ChangedTests.new(File.expand_path('..', __dir__))
    selected = selector.tests_for([%w[M test/support/git_template_fixture.rb]])
    %w[test/git_template_fixture_test.rb test/official_ruby_test.rb test/install_scenarios_test.rb
       test/release_preflight_test.rb test/release_publish_test.rb test/cli_opening_check_test.rb
       test/evidence_binding_test.rb test/private_delivery_test.rb].each do |file|
      assert_includes selected, file
    end
    assert_includes selector.tests_for([%w[M .github/windows/suite_pool.rb]]), 'test/git_template_fixture_test.rb'
  end
end

class GitTemplateFixtureInstallCloneTest < Minitest::Test
  include InstallScenarioSupport

  def test_clone_to_observes_added_branch_tag_and_head_change
    git('-C', @root, 'checkout', '-qb', 'stable')
    commit(@root, 'stable branch')
    git('-C', @root, 'push', '-q', 'origin', 'stable')
    git('-C', @root, 'tag', 'v9.9.9')
    git('-C', @root, 'push', '-q', 'origin', 'refs/tags/v9.9.9')
    git('-C', @remote, 'symbolic-ref', 'HEAD', 'refs/heads/stable')

    cloned = clone_to(File.join(@directory, 'cloned'))
    assert_equal 'stable', git('-C', cloned, 'branch', '--show-current').strip
    assert_includes git('-C', cloned, 'tag', '-l').lines.map(&:strip), 'v9.9.9'
  end
end

class GitTemplateFixtureReleaseRemoteTest < Minitest::Test
  include ReleasePreflightHelpers

  def test_bare_remote_is_self_contained_and_points_origin_to_checkout
    refute_path_exists File.join(@remote, 'objects', 'info', 'alternates')
    assert_equal @root, GitTemplateFixture.run_git(@remote, 'config', 'remote.origin.url').strip
    FileUtils.rm_rf(@root)
    Dir.mktmpdir('release-fetch') do |dir|
      output, error, status = Open3.capture3('git', 'clone', '-q', @remote, File.join(dir, 'cloned'))
      assert_predicate status, :success?, "#{output}\n#{error}"
      assert_equal @head, GitTemplateFixture.head_sha(File.join(dir, 'cloned'))
    end
  end
end

class GitTemplateFixtureReleasePublishRemoteTest < Minitest::Test
  include ReleasePublishFixture

  def test_publish_bare_remote_points_origin_to_this_tests_checkout
    remote = File.join(@directory, 'origin.git')
    refute_path_exists File.join(remote, 'objects', 'info', 'alternates')
    assert_equal @root, GitTemplateFixture.run_git(remote, 'config', 'remote.origin.url').strip
  end
end

module TimeoutCleanupTestSupport
  private

  def assert_reaped_and_removed(session, marker)
    pid, template_root = File.read(marker).lines.map(&:strip)
    refute session.alive?(pid.to_i)
    refute_path_exists template_root
    refute_path_exists File.dirname(template_root)
  end

  def assert_unstopped_state(out, calls, marker, session)
    pid, template_root = File.read(marker).lines.map(&:strip)
    assert_equal 2, calls.size
    assert_includes out, 'failed to stop worker'
    refute_includes out, 'next_test.rb'
    assert session.alive?(pid.to_i)
    assert_path_exists template_root
  end

  def reap_stray_worker(marker, session)
    return unless File.exist?(marker)

    pid, template_root = File.read(marker).lines.map(&:strip)
    WindowsSession.new(session.root).stop(pid.to_i)
    Process.wait2(pid.to_i)
  rescue Errno::ECHILD
    nil
  ensure
    FileUtils.rm_rf(File.dirname(template_root)) if template_root
  end

  def write_hung_child(dir, name, marker, release: nil)
    script = File.join(dir, name)
    helper = File.expand_path('support/git_template_fixture', __dir__)
    wait = release ? release_exit_snippet(release) : 'sleep 60'
    File.write(script, <<~RUBY)
      require #{helper.inspect}
      template = GitTemplateFixture.fetch(:timeout_probe) { |d| File.write(File.join(d, 'data'), 'x') }
      File.write(#{"#{marker}.tmp".inspect}, "\#{Process.pid}\\n\#{File.dirname(template)}\\n")
      File.rename(#{"#{marker}.tmp".inspect}, #{marker.inspect})
      #{wait}
    RUBY
    script
  end

  def release_exit_snippet(release)
    "sleep 0.05 until File.exist?(#{release.inspect})\nFile.write(#{"#{release}.done".inspect}, '1')\nProcess.exit!(1)"
  end

  def write_exiting_child(dir, name, marker)
    script = File.join(dir, name)
    File.write(script, "sleep 0.05 until File.exist?(#{marker.inspect})\n")
    script
  end

  def write_marker_child(dir, name, marker)
    script = File.join(dir, name)
    File.write(script, "File.write(#{marker.inspect}, 'started')\n")
    script
  end

  def flakey_stop_session(dir, scripts, fail_count:, on_stop: nil)
    calls = []
    session = timeout_session(dir, scripts)
    real_stop = session.method(:stop)
    session.define_singleton_method(:stop) do |pid|
      calls << pid
      on_stop&.call(calls.size)
      calls.size <= fail_count ? false : real_stop.call(pid)
    end
    [session, calls]
  end

  def timeout_session(dir, scripts)
    session = WindowsSession.new(dir)
    session.define_singleton_method(:suite_child_env) { {} }
    session.define_singleton_method(:suite_file_command) do |file|
      [RbConfig.ruby, '--disable-gems', scripts.fetch(file)]
    end
    session
  end

  def timeout_pool(session, marker, workers: 1, seconds: 30)
    pool = WindowsSuitePool.new(session, workers:, seconds:)
    pool.define_singleton_method(:stop_grace_seconds) { 0.1 }
    pool.define_singleton_method(:clock) do
      Process.clock_gettime(Process::CLOCK_MONOTONIC) + (File.exist?(marker) ? 100.0 : 0.0)
    end
    pool
  end

  def error_on_finish_pool(session)
    pool = WindowsSuitePool.new(session, workers: 2, seconds: 30)
    pool.define_singleton_method(:stop_grace_seconds) { 0.25 }
    pool.define_singleton_method(:classify) { |_run, _output| raise 'parent failure' }
    pool
  end

  def late_exit_pool(session, marker_a, release_a)
    pool = timeout_pool(session, marker_a, workers: 2, seconds: 30)
    pool.define_singleton_method(:start_next) do
      super()
      @active.last.instance_variable_set(:@deadline, clock + 1000) if @active.last&.file == 'busy_test.rb'
    end
    pool.define_singleton_method(:track_unstopped) do |run|
      super(run)
      File.write(release_a, 'go')
    end
    pool
  end

  def late_exit_scripts(dir, marker_a, release_a, started_c)
    { 'hung_test.rb' => write_hung_child(dir, 'hung_test.rb', marker_a, release: release_a),
      'busy_test.rb' => write_exiting_child(dir, 'busy_test.rb', started_c),
      'queued_test.rb' => write_marker_child(dir, 'queued_test.rb', started_c) }
  end
end

class GitTemplateFixtureTimeoutCleanupTest < Minitest::Test
  include TimeoutCleanupTestSupport

  def test_windows_suite_pool_retries_failed_stop_and_removes_cache_after_timeout
    Dir.mktmpdir('suite-pool-timeout') do |dir|
      marker = File.join(dir, 'template-root.txt')
      script = write_hung_child(dir, 'hung_test.rb', marker)
      session, calls = flakey_stop_session(dir, { 'hung_test.rb' => script }, fail_count: 1)
      pool = timeout_pool(session, marker)

      capture_io { refute pool.run(['hung_test.rb']) }
      assert_equal 2, calls.size
      assert_reaped_and_removed(session, marker)
    end
  end

  def test_windows_suite_pool_reaps_live_worker_before_removing_cache_on_error
    Dir.mktmpdir('suite-pool-error') do |dir|
      marker = File.join(dir, 'live-worker.txt')
      scripts = { 'fail_test.rb' => write_exiting_child(dir, 'fail_test.rb', marker),
                  'hung_test.rb' => write_hung_child(dir, 'hung_test.rb', marker) }
      session, calls = flakey_stop_session(dir, scripts, fail_count: 1)
      pool = error_on_finish_pool(session)

      capture_io { assert_raises(RuntimeError) { pool.run(%w[fail_test.rb hung_test.rb]) } }
      assert_equal 2, calls.size
      assert_reaped_and_removed(session, marker)
    end
  end

  def test_windows_suite_pool_keeps_cache_and_blocks_slot_when_stop_fails
    Dir.mktmpdir('suite-pool-unstopped') do |dir|
      marker = File.join(dir, 'unstopped.txt')
      scripts = { 'hung_test.rb' => write_hung_child(dir, 'hung_test.rb', marker),
                  'next_test.rb' => write_exiting_child(dir, 'next_test.rb', marker) }
      session, calls = flakey_stop_session(dir, scripts, fail_count: 10)
      out, = capture_io { refute timeout_pool(session, marker).run(%w[hung_test.rb next_test.rb]) }
      assert_unstopped_state(out, calls, marker, session)
    ensure
      reap_stray_worker(marker, session) if marker && session
    end
  end

  def test_windows_suite_pool_reaps_late_exit_and_reuses_slot_while_sibling_runs
    Dir.mktmpdir('suite-pool-late') do |dir|
      marker_a, release_a, started_c = %w[a.txt release_a started_c].map { |name| File.join(dir, name) }
      session, = flakey_stop_session(dir, late_exit_scripts(dir, marker_a, release_a, started_c), fail_count: 10)
      pool = late_exit_pool(session, marker_a, release_a)
      out, = capture_io { refute pool.run(%w[hung_test.rb busy_test.rb queued_test.rb]) }
      assert_late_exit_recovered(out, session, marker_a)
    ensure
      reap_stray_worker(marker_a, session) if marker_a && session
    end
  end

  def test_windows_suite_pool_reports_failed_cache_removal
    Dir.mktmpdir('suite-slot-locked') do |dir|
      script = write_marker_child(dir, 'ok_test.rb', File.join(dir, 'ran.txt'))
      pool = locked_cleanup_pool(timeout_session(dir, { 'ok_test.rb' => script }))
      out, = capture_io { refute pool.run(['ok_test.rb']) }
      assert_includes out, 'failed to remove template cache'
    ensure
      FileUtils.rm_rf(pool.instance_variable_get(:@locked_dir)) if pool
    end
  end

  private

  def assert_late_exit_recovered(out, session, marker_a)
    assert_includes out, 'PASS queued_test.rb'
    assert_includes out, 'PASS busy_test.rb'
    assert_reaped_and_removed(session, marker_a)
  end

  def locked_cleanup_pool(session)
    pool = WindowsSuitePool.new(session, workers: 1, seconds: 30)
    pool.define_singleton_method(:start_next) do
      super()
      slot = @active.last
      @locked_dir = slot.templates
      slot.define_singleton_method(:remove_templates) { |_path| raise Errno::EACCES, 'locked' }
    end
    pool
  end
end

class GitTemplateFixtureStaleSlotTest < Minitest::Test
  include TimeoutCleanupTestSupport

  def test_windows_suite_pool_reaps_stale_unstopped_before_abandoning_queue
    Dir.mktmpdir('suite-pool-stale') do |dir|
      marker_a, marker_b, release_a = %w[a.txt b.txt release_a].map { |name| File.join(dir, name) }
      session, = flakey_stop_session(dir, stale_unstopped_scripts(dir, marker_a, marker_b, release_a), fail_count: 10)
      pool = stale_unstopped_pool(session, marker_a, marker_b, release_a)
      out, = capture_io { refute pool.run(%w[hung_a.rb hung_b.rb queued_test.rb]) }
      assert_includes out, 'PASS queued_test.rb'
      assert_reaped_and_removed(session, marker_a)
    ensure
      [marker_a, marker_b].each { |path| reap_stray_worker(path, session) if path && session }
    end
  end

  private

  def stale_unstopped_scripts(dir, marker_a, marker_b, release_a)
    { 'hung_a.rb' => write_hung_child(dir, 'hung_a.rb', marker_a, release: release_a),
      'hung_b.rb' => write_hung_child(dir, 'hung_b.rb', marker_b),
      'queued_test.rb' => write_marker_child(dir, 'queued_test.rb', File.join(dir, 'queued.txt')) }
  end

  def stale_unstopped_pool(session, marker_a, marker_b, release_a)
    tracked = []
    pool = WindowsSuitePool.new(session, workers: 2, seconds: 30)
    pool.define_singleton_method(:stop_grace_seconds) { 0.1 }
    install_ordered_deadlines(pool, marker_a, marker_b, tracked)
    install_stale_release(pool, release_a, tracked)
  end

  def install_ordered_deadlines(pool, marker_a, marker_b, tracked)
    pool.define_singleton_method(:start_next) do
      super()
      @active.last.instance_variable_set(:@deadline, clock + 100) if @active.last&.file == 'hung_b.rb'
    end
    pool.define_singleton_method(:clock) do
      offset = File.exist?(marker_a) && File.exist?(marker_b) ? 50.0 : 0.0
      offset = 150.0 if tracked.include?('hung_a.rb')
      Process.clock_gettime(Process::CLOCK_MONOTONIC) + offset
    end
  end

  def install_stale_release(pool, release_a, tracked)
    test = self
    pool.define_singleton_method(:track_unstopped) do |run|
      if run.file == 'hung_b.rb'
        test.assert_equal ['hung_a.rb'], @unstopped.map(&:file)
        test.send(:release_and_await_exit, release_a)
      end
      super(run)
      tracked << run.file
    end
    pool
  end

  def release_and_await_exit(release_a)
    File.write(release_a, 'go')
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5.0
    sleep 0.05 until File.exist?("#{release_a}.done") || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    assert_path_exists "#{release_a}.done"
    sleep 0.05
  end
end
