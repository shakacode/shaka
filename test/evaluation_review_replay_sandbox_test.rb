# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/review_replay'
require_relative '../eval/lib/shaka/evaluation/review_replay_sandbox'

class EvaluationReviewReplaySandboxTest < Minitest::Test
  Sandbox = Shaka::Evaluation::ReviewReplaySandbox
  PROBE_SCRIPT = <<~SH
    #!/bin/sh
    [ -n "$PROBE_ARGS_LOG" ] && printf '%s\n' "$@" >> "$PROBE_ARGS_LOG"
    for target; do :; done
    case "$target:$PROBE_RESULT" in
      */control:fail-control) printf 'stubbed sandbox startup error\n' >&2; exit 1 ;;
      */control:*|*/auth.json:read-login) printf 'replay-canary\n' ;;
      */prior-transcript.jsonl:missing-transcript) printf 'cat: %s: No such file or directory\n' "$target" >&2; exit 1 ;;
      *) printf 'cat: %s: Operation not permitted\n' "$target" >&2; exit 1 ;;
    esac
  SH

  def test_launcher_replaces_the_read_only_default_with_fixture_permissions
    Dir.mktmpdir do |state|
      fixture, home = mkdirs(state, 'fixture', 'codex-home')
      args = Sandbox.exec_arguments(fixture, %w[exec -s read-only --ignore-user-config --json -], denied: [state, home])

      assert_equal %w[-a never exec], args.first(3)
      assert_includes args, %(default_permissions="shaka-review-replay")
      assert_includes args, %(permissions.shaka-review-replay.network.enabled=false)
      assert_includes args, "permissions.shaka-review-replay.filesystem=#{expected_filesystem(fixture, [state, home])}"
      assert_equal %w[--ignore-user-config --json -], args.last(3)
    end
  end

  def test_launcher_refuses_unrecognized_helper_shape
    assert_raises(ArgumentError) { Sandbox.exec_arguments(Dir.pwd, %w[exec -s workspace-write]) }
  end

  def test_preflight_requires_explicit_private_file_denials
    Dir.mktmpdir do |scratch|
      args_log = File.join(scratch, 'probe-args.log')
      Sandbox.verify(fake_probe(scratch), { 'PROBE_RESULT' => 'deny', 'PROBE_ARGS_LOG' => args_log }, scratch)

      logged = File.read(args_log)
      expected_temp_denied.each { |dir| assert_includes logged, "#{dir.to_json}=\"none\"" }
      assert_match(/sandbox-check-[^"]+"="none"/, logged)
      assert_match(%r{sandbox-check-[^"]+/codex-home"="none"}, logged)
      assert_match(%r{sandbox-check-[^"]+/fixture"="read"}, logged)
    end
  end

  def test_preflight_reports_a_readable_login_canary
    error = failed_preflight('read-login')

    assert_includes error.message, 'dummy login file was readable'
    assert_includes error.message, 'eval/review-replay/README.md'
  end

  def test_preflight_reports_an_inconclusive_transcript_probe
    error = failed_preflight('missing-transcript')

    assert_includes error.message, 'dummy prior transcript did not receive an explicit permission denial'
  end

  def test_preflight_reports_an_unreadable_control_without_spilling_probe_output
    error = failed_preflight('fail-control')

    assert_includes error.message, 'fixture control file was not readable'
    refute_includes error.message, 'stubbed sandbox startup error'
  end

  private

  def mkdirs(root, *names)
    names.map { |name| File.join(root, name).tap { |path| Dir.mkdir(path, 0o700) } }
  end

  def expected_temp_denied
    Sandbox::TEMP_DENIED.select { |path| File.exist?(path) }.map { |path| File.realpath(path) }.uniq
  end

  def expected_filesystem(fixture, denied)
    entries = { ':minimal' => 'read' }
    (expected_temp_denied + denied.map { |path| File.realpath(path) }).uniq.each { |path| entries[path] = 'none' }
    entries[File.realpath(fixture)] = 'read'
    "{#{entries.map { |path, mode| "#{path.to_json}=#{mode.to_json}" }.join(',')}}"
  end

  def failed_preflight(result)
    Dir.mktmpdir do |scratch|
      assert_raises(IOError) { Sandbox.verify(fake_probe(scratch), { 'PROBE_RESULT' => result }, scratch) }
    end
  end

  def fake_probe(scratch)
    path = File.join(scratch, 'codex')
    File.write(path, PROBE_SCRIPT, perm: 0o700)
    path
  end
end

class EvaluationReviewReplayLauncherTest < Minitest::Test
  Sandbox = Shaka::Evaluation::ReviewReplaySandbox
  LAUNCHER = File.expand_path('../eval/bin/replay-tools/codex', __dir__)

  def test_launcher_script_forwards_denied_directories_and_clears_replay_env
    Dir.mktmpdir do |state|
      fixture, home = mkdirs(state, 'fixture', 'codex-home')
      payload = run_launcher(state, fixture, [state, home])
      expected = "permissions.shaka-review-replay.filesystem=#{Sandbox.filesystem_rules(fixture, [state, home])}"

      assert_includes payload.fetch('argv'), expected
      assert_empty payload.fetch('replay_env')
    end
  end

  def test_launcher_script_refuses_missing_or_invalid_denied_configuration
    Dir.mktmpdir do |state|
      base = { 'SHAKA_REPLAY_CODEX' => RbConfig.ruby, 'SHAKA_REPLAY_FIXTURE' => state, 'SHAKA_REPLAY_DENIED' => nil }
      _, err, status = Open3.capture3(base, RbConfig.ruby, LAUNCHER, 'exec', '-s', 'read-only')

      refute_predicate status, :success?
      assert_includes err, 'Missing replay launcher configuration'
      assert_raises(ArgumentError) { Sandbox.decode_denied('not-json') }
      assert_raises(ArgumentError) { Sandbox.decode_denied('{"path":"/tmp"}') }
    end
  end

  def test_replay_capture_environment_denies_state_login_and_budget_directories
    Dir.mktmpdir do |root|
      state, fixture, home, budget = mkdirs(root, 'state', 'fixture', 'codex-home', 'budget')
      env = replay_capture_environment(state:, fixture:, home:, budget:)

      assert_equal [state, home, budget].map { |dir| File.realpath(dir) },
                   JSON.parse(env.fetch('SHAKA_REPLAY_DENIED'))
    end
  end

  private

  def mkdirs(root, *names)
    names.map { |name| File.join(root, name).tap { |path| Dir.mkdir(path, 0o700) } }
  end

  def run_launcher(state, fixture, denied)
    env = Sandbox.environment(echo_codex(state), fixture, ENV.fetch('PATH'), denied:)
    output, error, status = Open3.capture3(env, RbConfig.ruby, LAUNCHER,
                                           *%w[exec -s read-only --ignore-user-config --json -])
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def echo_codex(directory)
    path = File.join(directory, 'echo-codex')
    File.write(path, <<~RUBY, perm: 0o700)
      #!#{RbConfig.ruby}
      require 'json'
      puts JSON.generate('argv' => ARGV, 'replay_env' => ENV.keys.select { |k| k.start_with?('SHAKA_REPLAY_') })
    RUBY
    path
  end

  def replay_capture_environment(state:, fixture:, home:, budget:)
    replay = Shaka::Evaluation::ReviewReplay.new(reviewer: 'codex', directory: state, budget:)
    replay.instance_variable_set(:@codex_executable, RbConfig.ruby)
    replay.instance_variable_set(:@environment, { 'CODEX_HOME' => home })
    replay.send(:capture_environment, fixture, state)
  end
end
