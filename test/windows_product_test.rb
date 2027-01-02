# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../.github/windows/product'

module WindowsProductTestHelpers
  REPO_ROOT = File.expand_path('..', __dir__)

  private

  def stubbed_product(capture: ['', '', true], env: nil, windows: false)
    product = WindowsProduct.new(REPO_ROOT)
    stub_product_methods(product, capture:, env:, windows:)
    product
  end

  def stub_product_methods(product, capture:, env:, windows:)
    product.define_singleton_method(:git_output) { |*_args| 'a' * 40 }
    product.define_singleton_method(:windows?) { windows }
    product.define_singleton_method(:path_environment) { env } if env
    product.define_singleton_method(:scoped_native_path) { { 'PATH' => ENV.fetch('PATH', '') } } unless env
    product.define_singleton_method(:capture) do |command, seconds|
      capture.respond_to?(:call) ? capture.call(command, seconds) : capture
    end
  end

  def write_executable(path)
    File.write(path, '')
    File.chmod(0o755, path)
  end
end

class WindowsProductDiagnosticsTest < Minitest::Test
  include WindowsProductTestHelpers

  CRASH_DUMP = ([
    'D:/a/shaka/shaka/skills/shaka/lib/shaka/local_review/path_guard.rb:44: [BUG] Segmentation fault',
    'ruby 3.4.6 (2025-09-16 revision dbd83256b1) +PRISM [x64-mingw-ucrt]',
    '-- Control frame information -----------------------------------------------'
  ] + (1..8).map { |index| "frame #{index} #{'x' * 90}" } + ['FINAL_CRASH_MARKER']).join("\n")

  def test_review_run_reports_crash_stderr_header_and_tail_when_stdout_is_empty
    product = stubbed_product(capture: ['', CRASH_DUMP, false])
    error = nil

    output, = capture_io { error = assert_raises(RuntimeError) { product.send(:review_run) } }

    assert_includes error.message, 'review run returned no JSON'
    assert_includes error.message, '[BUG] Segmentation fault'
    assert_includes error.message, 'FINAL_CRASH_MARKER'
    assert_includes output, '[BUG] Segmentation fault'
    assert_includes output, 'FINAL_CRASH_MARKER'
  end

  def test_review_run_keeps_malformed_stdout_alongside_stderr_warnings
    product = stubbed_product(capture: ['{broken json', 'warning: fiddle loaded', false])
    error = nil

    capture_io { error = assert_raises(RuntimeError) { product.send(:review_run) } }

    assert_includes error.message, 'stderr=warning: fiddle loaded'
    assert_includes error.message, 'stdout={broken json'
  end

  def test_review_run_passes_when_lookup_returns_executable_missing
    json = JSON.generate('failure_stage' => 'executable_missing', 'reason' => 'claude is not on PATH')
    product = stubbed_product(capture: [json, '', false])

    output, = capture_io { product.send(:review_run) }

    assert_includes output, 'executable_missing: claude is not on PATH'
  end

  def test_evidence_run_logs_crash_header_and_tail_on_failure
    product = stubbed_product(capture: ['', CRASH_DUMP, false])
    error = nil

    output, = capture_io { error = assert_raises(RuntimeError) { product.send(:evidence_run) } }

    assert_includes output, 'helper failed:'
    assert_includes output, '[BUG] Segmentation fault'
    assert_includes output, 'FINAL_CRASH_MARKER'
    assert_includes error.message, '[BUG] Segmentation fault'
    assert_includes error.message, 'FINAL_CRASH_MARKER'
  end

  def test_evidence_run_rejects_empty_stdout_even_when_helper_exits_zero
    product = stubbed_product(capture: ['', '', true])
    error = nil

    capture_io { error = assert_raises(RuntimeError) { product.send(:evidence_run) } }

    assert_includes error.message, 'evidence run did not complete the test command'
  end

  def test_error_excerpt_keeps_start_and_end_for_few_long_lines
    product = stubbed_product
    text = ["HEAD_MARKER #{'a' * 350}", 'b' * 400, "TAIL_MARKER #{'c' * 50}"].join("\n")

    excerpt = product.error_excerpt(text)

    assert_operator excerpt.length, :<=, 700
    assert_includes excerpt, 'HEAD_MARKER'
    assert_includes excerpt, 'TAIL_MARKER'
  end
end

class WindowsProductPathTest < Minitest::Test
  include WindowsProductTestHelpers

  def test_evidence_run_and_review_run_scope_path_to_needed_native_directories
    with_fake_path_layout do |env, dirs|
      captured_envs = record_product_envs(env)

      assert_equal 2, captured_envs.size
      assert_scoped_entries(captured_envs, dirs)
    end
  end

  def test_scoped_native_path_skips_bare_git_file_on_windows
    with_fake_path_layout do |env, dirs|
      write_executable(File.join(dirs[:extra], 'git'))
      product = stubbed_product(env:, windows: true)
      passed = nil

      capture_io { passed = product.send(:scoped_native_path) }

      entries = passed.fetch('PATH').split(File::PATH_SEPARATOR)
      assert_equal dirs[:git_cmd], entries.first
      refute_includes entries, dirs[:extra]
    end
  end

  def test_native_path_keeps_wider_filtered_entries_for_install_and_start_tests
    with_fake_path_layout do |env, dirs|
      product = stubbed_product(env:, windows: true)
      passed = nil

      capture_io { passed = product.send(:native_path) }

      entries = passed.fetch('PATH').split(File::PATH_SEPARATOR)
      assert_includes entries, dirs[:extra]
      assert_includes entries, dirs[:git_cmd]
      refute_includes entries, dirs[:git_usr]
    end
  end

  def test_scoped_native_path_refuses_missing_git_executable
    Dir.mktmpdir('windows-product-nogit-') do |dir|
      product = stubbed_product(env: { 'PATH' => dir, 'SystemRoot' => dir }, windows: true)

      error = assert_raises(RuntimeError) { product.send(:scoped_native_path) }
      assert_includes error.message, 'no executable git.exe'
    end
  end

  def test_scoped_native_path_refuses_remaining_unix_tools
    Dir.mktmpdir('windows-product-unix-') do |dir|
      git_dir = File.join(dir, 'custom-bin')
      Dir.mkdir(git_dir)
      write_executable(File.join(git_dir, 'git.exe'))
      File.write(File.join(git_dir, 'sh.exe'), '')
      product = stubbed_product(env: { 'PATH' => git_dir, 'SystemRoot' => dir }, windows: true)

      error = assert_raises(RuntimeError) { product.send(:scoped_native_path) }
      assert_includes error.message, 'sh.exe'
    end
  end

  private

  def record_product_envs(env)
    captured = []
    capture = ->(command, _) { fake_product_reply(captured, command) }
    product = stubbed_product(capture:, env:, windows: true)
    capture_io do
      product.send(:evidence_run)
      product.send(:review_run)
    end
    captured
  end

  def fake_product_reply(captured, command)
    captured << command.first
    return [JSON.generate('status' => 'completed', 'exit_code' => 0), '', true] if command.include?('evidence')

    [JSON.generate('failure_stage' => 'executable_missing', 'reason' => 'claude is not on PATH'), '', false]
  end

  def assert_scoped_entries(captured_envs, dirs)
    expected = [dirs[:git_cmd], File.dirname(RbConfig.ruby), dirs[:system32], dirs[:system_root]]
    captured_envs.each do |passed|
      entries = passed.fetch('PATH').split(File::PATH_SEPARATOR)
      assert_equal expected, entries
      refute_includes entries, dirs[:extra]
      refute_includes entries, dirs[:git_usr]
    end
  end

  def with_fake_path_layout
    Dir.mktmpdir('windows-product-path-') do |base|
      dirs = create_fake_path_dirs(base)
      path = [dirs[:git_usr], dirs[:extra], dirs[:git_cmd], dirs[:system32]].join(File::PATH_SEPARATOR)
      yield({ 'PATH' => path, 'SystemRoot' => dirs[:system_root] }, dirs)
    end
  end

  def create_fake_path_dirs(base)
    dirs = { git_usr: File.join(base, 'Git', 'usr', 'bin'), git_cmd: File.join(base, 'Git', 'cmd'),
             extra: File.join(base, 'Chocolatey', 'bin'), system_root: File.join(base, 'Windows'),
             system32: File.join(base, 'Windows', 'System32') }
    dirs.each_value { |dir| FileUtils.mkdir_p(dir) }
    File.write(File.join(dirs[:git_usr], 'sh.exe'), '')
    write_executable(File.join(dirs[:git_cmd], 'git.exe'))
    dirs
  end
end

class WindowsControlCheckoutTest < Minitest::Test
  def test_control_checks_out_only_the_launcher
    Dir.mktmpdir do |root|
      path = WindowsProductInstall::HELPER
      prepare_repository(root, path)
      check_control(root) do |control|
        assert_equal "launcher\r\n", File.binread(File.join(control, path))
        refute_path_exists File.join(control, 'unrelated')
      end
    end
  end

  def test_missing_launcher_preserves_the_installer_failure
    product = WindowsProduct.new(__dir__)
    product.define_singleton_method(:check_inherited) { |*| nil }
    Dir.mktmpdir do |home|
      result = product.send(:install_home, home, 'candidate') { ['clone refused', false, nil] }
      assert_equal ['clone refused', false, nil], result
    end
  end

  def test_control_detects_attributes_that_prevent_conversion
    Dir.mktmpdir do |root|
      prepare_repository(root, WindowsProductInstall::HELPER)
      File.write(File.join(root, '.gitattributes'), "* -text\n")
      commit(root)
      error = assert_raises(RuntimeError) { check_control(root) }
      assert_includes error.message, 'kept LF'
    end
  end

  def test_control_and_release_fixture_copy_packfiles_instead_of_hardlinking
    Dir.mktmpdir do |root|
      prepare_release_repository(root)
      source_idx = Dir.glob(File.join(root, '.git/objects/pack/*.idx')).first
      assert source_idx, 'expected git gc to create a packfile index'
      check_control(root) { |control| assert_copied_pack_idx(source_idx, File.join(control, '.git')) }
      assert_release_fixture_copies_pack_idx(root, source_idx)
    end
  end

  private

  def prepare_release_repository(root)
    prepare_repository(root, WindowsProductInstall::HELPER)
    version = File.join(root, 'skills/shaka/lib/shaka/version.rb')
    FileUtils.mkdir_p(File.dirname(version))
    File.write(version, "module Shaka\n  VERSION = '1.2.3'\nend\n")
    commit(root)
    git(root, 'gc', '--quiet')
  end

  def assert_release_fixture_copies_pack_idx(root, source_idx)
    product = WindowsProduct.new(root)
    WindowsTempDir.with('windows-release-fixture-') do |home|
      repository, = product.send(:release_fixture, home, 'candidate')
      assert_copied_pack_idx(source_idx, repository)
    end
  end

  def assert_copied_pack_idx(source_idx, git_dir)
    cloned_idx = Dir.glob(File.join(git_dir, 'objects/pack/*.idx')).first
    assert cloned_idx, "expected a packfile index under #{git_dir}"
    refute File.identical?(source_idx, cloned_idx), 'expected packfile index to be copied, not hardlinked'
  end

  def prepare_repository(root, path)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.binwrite(File.join(root, path), "launcher\n")
    File.write(File.join(root, 'unrelated'), 'other')
    git(root, 'init', '-q', '-b', 'candidate')
    commit(root)
  end

  def git(root, *)
    environment = GIT_ENV_CLEARED.merge('GIT_CONFIG_GLOBAL' => File::NULL)
    output, status = Open3.capture2e(environment, 'git', '-C', root, '-c', 'core.autocrlf=false', *)
    assert_predicate status, :success?, output
  end

  def commit(root)
    git(root, 'add', '.')
    git(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'fixture')
  end

  def check_control(root)
    product = WindowsProduct.new(root)
    product.define_singleton_method(:native_path) { {} }
    Dir.mktmpdir do |home|
      File.write(File.join(home, '.gitconfig'), "[core]\n\tautocrlf = true\n")
      capture_io { product.send(:check_inherited, home, 'candidate') }
      yield File.join(home, 'control') if block_given?
    end
  end
end

class WindowsInstallSectionsTest < Minitest::Test
  def test_installers_run_as_separate_sections_alongside_other_checks
    sections = WindowsProduct.sections(%w[product installs update-tests])
    assert_equal %w[product install_and_verify documented_install release_install update-tests], sections
    assert_equal sections, WindowsProduct.sections(sections)
  end

  def test_install_failure_is_reported_with_its_own_section_name
    product = WindowsProduct.new(Dir.pwd)
    product.define_singleton_method(:install) { raise 'branch creation failed' }
    output, = capture_io { product.run_install('documented_install') }
    refute_predicate product, :ok?
    assert_includes output, 'FAIL documented Windows install of a cloned checkout: RuntimeError: branch creation failed'
  end

  def test_unknown_section_cannot_invoke_an_arbitrary_method
    assert_raises(KeyError) { WindowsProduct.new(Dir.pwd).run_install('call') }
  end
end

class WindowsTempDirTest < Minitest::Test
  def test_clears_readonly_packfiles_and_directories_before_removal
    created = nil
    WindowsTempDir.with('windows-temp-dir-readonly-') do |home|
      created = home
      create_readonly_packfile(home)
    end

    refute_path_exists created
  end

  def test_retries_transient_eacces_during_teardown
    created, delays = run_stubbed_temp_dir(failures: 2, retry_delays: [0.01, 0.02, 0.04]) do |home|
      File.write(File.join(home, 'marker'), 'ok')
    end

    refute_path_exists created
    assert_equal [0.01, 0.02], delays
  end

  def test_raises_when_teardown_exhausts_retries_after_success
    created, delays = capture_temp_dir_error(Errno::EACCES, failures: 10)
    assert_equal [0.01, 0.02], delays
  ensure
    FileUtils.remove_entry(created) if created && File.exist?(created)
  end

  def test_preserves_block_error_when_teardown_also_fails
    created = nil
    delays = nil
    output, = capture_io do
      created, delays, error = capture_temp_dir_error(RuntimeError, failures: 10) { raise 'real install failure' }
      assert_equal 'real install failure', error.message
    end

    assert_equal [0.01, 0.02], delays
    assert_includes output, 'cleanup: Errno::EACCES:'
  ensure
    FileUtils.remove_entry(created) if created && File.exist?(created)
  end

  private

  def create_readonly_packfile(home)
    pack_dir = File.join(home, 'control/.git/objects/pack')
    FileUtils.mkdir_p(pack_dir)
    idx = File.join(pack_dir, 'pack-test.idx')
    File.write(idx, 'index')
    File.chmod(0o444, idx)
    File.chmod(0o555, pack_dir)
  end

  def capture_temp_dir_error(error_class, failures:, &block)
    created = nil
    delays = []
    error = assert_raises(error_class) do
      run_stubbed_temp_dir(failures:, retry_delays: [0.01, 0.02], delays:) do |home|
        created = home
        block&.call(home)
      end
    end
    [created, delays, error]
  end

  def run_stubbed_temp_dir(failures:, retry_delays:, delays: [])
    created = nil
    stub_remove_entry(failures:) do
      WindowsTempDir.with('windows-temp-dir-test-', retry_delays:, sleeper: ->(seconds) { delays << seconds }) do |home|
        created = home
        yield home if block_given?
      end
    end
    [created, delays]
  end

  def stub_remove_entry(failures:)
    original = FileUtils.method(:remove_entry)
    remaining = failures
    FileUtils.define_singleton_method(:remove_entry) do |path, *args|
      raise Errno::EACCES, path if remaining.positive? && (remaining -= 1) >= 0

      original.call(path, *args)
    end
    yield
  ensure
    FileUtils.define_singleton_method(:remove_entry, original)
  end
end
