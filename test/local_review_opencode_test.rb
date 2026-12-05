# frozen_string_literal: true

require_relative 'review_prompt_file_test'

# A repository whose trusted settings run a reviewer through OpenCode, and a fake `opencode` that
# records how it was launched and answers as `opencode run --format json` and its session export do.
module OpencodeReviewFixture
  include ReviewPromptFileFixture

  SESSION = 'ses_reviewfixture1'
  KIMI = { 'provider' => 'moonshot', 'model_family' => 'kimi', 'engine' => 'opencode',
           'model' => 'moonshotai/kimi-k3', 'effort' => 'high' }.freeze
  # FAKE_MODE picks the answer; FAKE_MODEL is the PROVIDER/MODEL the stored session reports.
  OPENCODE = <<~'RUBY'
    require 'json'
    session = ENV.fetch('FAKE_SESSION')
    event = ->(type, part) { puts JSON.generate(type:, sessionID: session, part:) }
    if ARGV == ['--version']
      puts 'opencode v2.4.4'
    elsif ARGV.first == 'api'
      File.write(ENV.fetch('API_TRACE'), Dir.pwd)
      exit 1 unless ARGV == ['api', 'get', "/api/experimental/session/#{session}/export"]
      provider, model = ENV.fetch('FAKE_MODEL').split('/', 2)
      reply = { type: 'assistant', id: 'msg_reply', model: { id: model, providerID: provider, variant: 'high' },
                tokens: { input: 1000, output: 200, reasoning: 50, cache: { read: 0, write: 0 } },
                time: { created: 1_796_000_000_001, completed: 1_796_000_000_002 } }
      user = { type: 'user', id: 'msg_user', time: { created: 1_796_000_000_000 } }
      puts JSON.generate(data: { info: { id: session, model: { id: model } }, messages: [user, reply] })
    else
      prompt = STDIN.read
      files = Dir.glob('**/*', File::FNM_DOTMATCH).reject { |path| File.basename(path) == '.' }.sort
      env = ENV.slice('OPENCODE_DISABLE_PROJECT_CONFIG', 'OPENCODE_CONFIG_CONTENT', 'OPENCODE_SESSION_ID')
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(args: ARGV, prompt:, cwd: Dir.pwd, files:, env:))
      head, reviewer, effort = prompt.match(/REVIEWED (\h{40}) BY (\S+) EFFORT (\S+)/).captures
      case ENV.fetch('FAKE_MODE')
      when 'ok'
        event.call('step_start', { messageID: 'msg_reply' })
        text = "No findings.\nREVIEWED #{head} BY #{reviewer} EFFORT #{effort} FINDINGS 0"
        event.call('text', { messageID: 'msg_reply', text: })
        event.call('step_finish', { messageID: 'msg_reply', reason: 'stop' })
      when 'refused'
        puts JSON.generate(type: 'error', sessionID: session,
                           error: { type: 'provider.no-route', message: 'Model unavailable' })
        exit 1
      when 'error' then puts JSON.generate(type: 'error', sessionID: session, error: { type: 'provider.auth' })
      when 'malformed' then puts 'not json'
      when 'unfinished' then event.call('step_finish', { messageID: 'msg_reply', reason: 'tool-calls' })
      when 'silent' then event.call('step_finish', { messageID: 'msg_reply', reason: 'stop' })
      when 'slow' then sleep 5
      end
    end
  RUBY

  private

  def with_opencode_repository(entry = KIMI)
    with_repository({ 'local_review_agents' => [entry] }) do |root, base, head, bin|
      File.write(File.join(root, '.git/info/exclude'), "untracked.txt\ntrace.json\napi-cwd\n", mode: 'a')
      File.write(File.join(root, 'untracked.txt'), "not committed\n")
      write_executable(bin, 'opencode', "#!#{RbConfig.ruby}\n#{OPENCODE}")
      yield [root, base, head, bin]
    end
  end

  # SETTINGS may name the reviewer, the fake's mode and session model, PATH, and extra arguments.
  def run_opencode_review(repo, settings = {})
    root, base, head, = repo
    Dir.mktmpdir('shaka-home') do |home|
      output, error, = Open3.capture3(opencode_environment(repo, home, settings), *COMMAND, 'review', 'run',
                                      '--root', root, '--base', base, '--head', head,
                                      '--reviewer', settings.fetch(:reviewer, 'moonshot/kimi'),
                                      '--criteria-ref', base, *settings.fetch(:extra, []), chdir: root)
      JSON.parse(output.empty? ? error : output)
    end
  end

  def opencode_environment(repo, home, settings)
    root, _base, _head, bin = repo
    { 'PATH' => settings.fetch(:path, "#{bin}:#{ENV.fetch('PATH')}"), 'REVIEW_TRACE' => File.join(root, 'trace.json'),
      'HOME' => home, 'API_TRACE' => File.join(root, 'api-cwd'), 'FAKE_MODE' => settings.fetch(:mode, 'ok'),
      'FAKE_SESSION' => SESSION,
      'FAKE_MODEL' => settings.fetch(:model, KIMI['model']), 'OPENCODE_SESSION_ID' => 'ses_parentsession' }
  end

  def trace(repo) = JSON.parse(File.read(File.join(repo.first, 'trace.json')))
end

class LocalReviewOpencodeTest < Minitest::Test
  include OpencodeReviewFixture

  def test_runs_the_configured_model_in_a_private_read_only_server
    with_opencode_repository do |repo|
      result = run_opencode_review(repo)
      invocation = trace(repo)

      assert_equal %w[completed moonshot/kimi opencode], result.values_at('status', 'reviewer', 'engine')
      assert_equal ['run', '--standalone', '--archived', '--format', 'json', '--agent', 'shaka-review', '--title',
                    'Shaka local review', '--model', 'moonshotai/kimi-k3#high'], invocation.fetch('args')
      assert_read_only_agent(invocation.fetch('env'))
      assert_equal 600, result.fetch('timeout_seconds')
    end
  end

  # Break caught: the reviewer reads the checkout, where untracked files and candidate settings live.
  def test_reads_only_an_export_of_the_reviewed_commit
    with_opencode_repository do |repo|
      result = run_opencode_review(repo)
      invocation = trace(repo)

      refute invocation.fetch('cwd').start_with?(repo.first)
      assert_export(invocation)
      assert_includes result.fetch('coverage'), 'through OpenCode'
    end
  end

  def test_records_the_session_model_and_token_usage
    with_opencode_repository do |repo|
      result = run_opencode_review(repo)
      column = result.dig('usage_record', 'columns', 0)

      assert_equal ["session:#{SESSION}", 'moonshotai/kimi-k3'], result.values_at('usage', 'model')
      assert_equal %w[opencode UNKNOWN], [result.dig('usage_record', 'host'), column.fetch('usd')]
      assert_equal %w[1000 200], column.values_at('input', 'output')
    end
  end

  # Break caught: the session read starts OpenCode in the checkout, whose settings it may load.
  def test_reads_the_session_from_outside_the_checkout
    with_opencode_repository do |repo|
      assert_equal 'completed', run_opencode_review(repo).fetch('status')

      refute File.read(File.join(repo.first, 'api-cwd')).start_with?(repo.first)
    end
  end

  # A vendor with its own CLI still runs through OpenCode, and without an effort the model's default variant runs.
  def test_a_cli_vendor_runs_through_opencode_with_the_default_variant
    entry = { 'provider' => 'anthropic', 'model_family' => 'claude', 'engine' => 'opencode',
              'model' => 'anthropic/claude-sonnet-5-5' }
    with_opencode_repository(entry) do |repo|
      result = run_opencode_review(repo, reviewer: 'anthropic/claude', model: entry['model'])

      assert_equal 'anthropic/claude-sonnet-5-5', trace(repo).fetch('args').last
      assert_equal %w[completed opencode opencode], [*result.values_at('status', 'engine'),
                                                     result.dig('usage_record', 'host')]
    end
  end

  # Break caught: a PR adds `engine: opencode` to its own settings to choose how it is reviewed.
  def test_candidate_settings_cannot_choose_the_engine
    with_repository do |root, base, _head, bin|
      File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(seam('local_review_agents' => [KIMI])))
      commit!(root, 'candidate engine')
      write_executable(bin, 'opencode', "#!#{RbConfig.ruby}\n#{OPENCODE}")
      result = run_opencode_review([root, base, git!(root, 'rev-parse', 'HEAD').strip, bin])

      assert_equal ['setup_failure', 'Unsupported local reviewer'], result.values_at('failure_stage', 'reason')
      refute_path_exists File.join(root, 'trace.json')
    end
  end

  private

  def assert_read_only_agent(env)
    assert_equal 'true', env.fetch('OPENCODE_DISABLE_PROJECT_CONFIG')
    refute env.key?('OPENCODE_SESSION_ID')
    rules = JSON.parse(env.fetch('OPENCODE_CONFIG_CONTENT')).dig('agents', 'shaka-review', 'permissions')
    assert_equal([%w[* deny], %w[read allow], %w[glob allow], %w[grep allow]],
                 rules.map { |rule| rule.values_at('action', 'effect') })
  end

  def assert_export(invocation)
    assert_includes invocation.fetch('files'), '.agents/shaka/config.yml'
    refute_includes invocation.fetch('files'), 'untracked.txt'
    assert_includes invocation.fetch('prompt'), 'This OpenCode reviewer cannot run Git or shell commands'
    assert_includes invocation.fetch('prompt'), invocation.fetch('cwd')
  end
end

class LocalReviewOpencodeFailureTest < Minitest::Test
  include OpencodeReviewFixture

  def test_a_missing_opencode_is_confirmed_executable_missing
    with_opencode_repository do |repo|
      bin = repo.last
      File.unlink(File.join(bin, 'opencode'))
      File.symlink(RbConfig.ruby, File.join(bin, 'ruby'))
      File.symlink(TEST_GIT, File.join(bin, 'git'))
      result = run_opencode_review(repo, path: bin)

      assert_equal %w[executable_missing confirmed], result.values_at('failure_stage', 'skip_evidence')
      assert_includes result.fetch('reason'), 'opencode is not on PATH'
    end
  end

  # A model or variant the account cannot use is reported, never retried with another model.
  def test_errors_and_timeouts_are_cli_failures_with_diagnostics_outside_the_checkout
    with_opencode_repository do |repo|
      { 'refused' => 'opencode run exited 1', 'error' => 'opencode run reported an error' }.each do |mode, reason|
        assert_cli_failure(run_opencode_review(repo, mode:), repo.first, reason)
      end
      slow = run_opencode_review(repo, mode: 'slow', extra: %w[--timeout-seconds 1])
      assert_includes slow.fetch('reason'), 'opencode run timed out after 1s'
    end
  end

  def test_malformed_unfinished_and_empty_output_fail_report_validation
    with_opencode_repository do |repo|
      { 'malformed' => 'malformed JSON', 'unfinished' => 'no finished review',
        'silent' => 'returned no review' }.each do |mode, reason|
        result = run_opencode_review(repo, mode:)

        assert_equal 'report_validation', result.fetch('failure_stage'), mode
        assert_includes result.fetch('reason'), reason
      end
    end
  end

  private

  def assert_cli_failure(result, root, reason)
    assert_equal %w[cli_failure requires_cause_review], result.values_at('failure_stage', 'skip_evidence')
    assert_includes result.fetch('reason'), reason
    refute result.fetch('diagnostic_path').start_with?(root)
    File.unlink(result.fetch('diagnostic_path'))
  end
end
