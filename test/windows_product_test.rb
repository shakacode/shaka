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
end

class WindowsProductDiagnosticsTest < Minitest::Test
  include WindowsProductTestHelpers

  CRASH_DUMP = ([
    'D:/a/shaka/shaka/skills/shaka/lib/shaka/local_review/path_guard.rb:44: [BUG] Segmentation fault',
    'ruby 3.4.6 (2025-09-16 revision dbd83256b1) +PRISM [x64-mingw-ucrt]',
    '-- Control frame information -----------------------------------------------',
    'c:0048 p:---- s:0270 e:000269 CFUNC  :join',
    'c:0047 p:0008 s:0264 e:000263 BLOCK  path_guard.rb:44 [FINISH]'
  ] + (1..30).map { |index| "#{index} D:/a/shaka/shaka/lib/feature_#{index}.rb" }).join("\n")

  def test_review_run_reports_crash_stderr_header_when_stdout_is_empty
    product = stubbed_product(capture: ['', CRASH_DUMP, false])
    error = nil

    output, = capture_io { error = assert_raises(RuntimeError) { product.send(:review_run) } }

    assert_includes error.message, 'review run returned no JSON'
    assert_includes error.message, '[BUG] Segmentation fault'
    assert_includes error.message, 'feature_30.rb'
    assert_includes output, '[BUG] Segmentation fault'
  end

  def test_review_run_falls_back_to_stdout_when_stderr_is_empty
    product = stubbed_product(capture: ['unexpected plain stdout', '', false])
    error = nil

    capture_io { error = assert_raises(RuntimeError) { product.send(:review_run) } }

    assert_includes error.message, 'review run returned no JSON: unexpected plain stdout'
  end

  def test_review_run_passes_when_lookup_returns_executable_missing
    json = JSON.generate('failure_stage' => 'executable_missing', 'reason' => 'claude is not on PATH')
    product = stubbed_product(capture: [json, '', false])

    output, = capture_io { product.send(:review_run) }

    assert_includes output, 'executable_missing: claude is not on PATH'
  end

  def test_evidence_run_logs_crash_header_on_failure
    product = stubbed_product(capture: ['', CRASH_DUMP, false])
    error = nil

    output, = capture_io { error = assert_raises(RuntimeError) { product.send(:evidence_run) } }

    assert_includes output, 'helper failed:'
    assert_includes output, '[BUG] Segmentation fault'
    assert_includes output, 'feature_30.rb'
    assert_includes error.message, '[BUG] Segmentation fault'
  end

  def test_evidence_run_rejects_empty_stdout_even_when_helper_exits_zero
    product = stubbed_product(capture: ['', '', true])
    error = nil

    capture_io { error = assert_raises(RuntimeError) { product.send(:evidence_run) } }

    assert_includes error.message, 'evidence run did not complete the test command'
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

  def test_native_path_keeps_wider_filtered_entries_for_install_and_start_tests
    with_fake_path_layout do |env, dirs|
      product = stubbed_product(env: env, windows: true)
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
      assert_includes error.message, 'no git'
    end
  end

  def test_scoped_native_path_refuses_remaining_unix_tools
    Dir.mktmpdir('windows-product-unix-') do |dir|
      git_dir = File.join(dir, 'custom-bin')
      Dir.mkdir(git_dir)
      File.write(File.join(git_dir, 'git.exe'), '')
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
    File.write(File.join(dirs[:git_cmd], 'git.exe'), '')
    dirs
  end
end
