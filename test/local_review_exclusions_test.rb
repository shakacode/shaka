# frozen_string_literal: true

require_relative 'local_review_test'

# Builds a synthetic repository whose trusted settings exclude a tracked file holding a fake value.
module LocalReviewExclusionFixture
  include LocalReviewFixture

  COMMAND = LocalReviewCodexTest::COMMAND
  SECRET = 'config/secret.txt'
  CANARY = 'FAKE-CANARY-7d1f'
  CHECKPOINT_CONTENT = {
    summary: 'Calls the new method.',
    intent: { why: 'The old call fails.', scope: 'One caller.', safe_because: 'A test covers it.',
              user_impact: 'None expected.' },
    verification: { checks: ['`caller_test` passes.'], not_verified: 'Nothing.' },
    checkpoint: { audience: 'Maintainers', repair_history: 'None' }
  }.freeze

  private

  def with_exclusions(paths: [SECRET], linked: false, change: {})
    with_repository do |root, _base, _head, bin|
      write(root, '.agents/shaka/config.yml', YAML.dump('review' => { 'local_excluded_paths' => paths }))
      write(root, SECRET, "password: #{CANARY}\n" * 4)
      base = commit_all!(root, 'caller.rb' => "old_call\n")
      head = commit_all!(root, 'caller.rb' => "new_call\n", **change)
      yield checkout(root, bin, linked), base, head, bin
    end
  end

  def checkout(root, bin, linked)
    return root unless linked

    File.join(bin, 'linked').tap { |path| git!(root, 'worktree', 'add', '--detach', path) }
  end

  # A nil value deletes the file.
  def commit_all!(root, files)
    files.each { |path, text| text ? write(root, path, text) : File.unlink(File.join(root, path)) }
    git!(root, 'add', '-A')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', 'files')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def write(root, path, text)
    target = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(target))
    File.write(target, text)
  end

  # `opened` is what the fake sandbox says it could open; 0 is the export.
  def fake_reviewers(bin, head, opened: "0\n")
    write_executable(bin, 'codex', fake_reviewer(<<~RUBY))
      (print #{opened.inspect}; exit) if ARGV.first == 'sandbox'
      record(ENV.fetch('SHAKA_REVIEW_COMMIT_DIR'))
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "#{attested(head, 'openai/codex EFFORT UNKNOWN')}")
    RUBY
    write_executable(bin, 'claude', fake_reviewer(<<~RUBY))
      record(ARGV.fetch(ARGV.index('--add-dir') + 1))
      puts JSON.generate({ is_error: false, result: "#{attested(head, 'anthropic/claude EFFORT medium')}" })
    RUBY
  end

  def attested(head, reviewer) = "no findings\\nREVIEWED #{head} BY #{reviewer} FINDINGS 0"

  # Records everything the reviewer receives: arguments, prompt, and each exported file.
  def fake_reviewer(body)
    <<~RUBY
      #!/usr/bin/env ruby
      require 'json'
      def record(export)
        paths = Dir.glob('**/*', File::FNM_DOTMATCH, base: export).select { |path| File.file?(File.join(export, path)) }
        files = paths.to_h { |path| [path, File.read(File.join(export, path))] }
        File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ args: ARGV, prompt: STDIN.read, files: }))
      end
      #{body}
    RUBY
  end

  def review(checkout, base, head, bin, **)
    trace = File.join(bin, 'trace.json')
    output, = run_review(checkout, base, head, bin,
                         { env: { 'REVIEW_TRACE' => trace }, ledger: File.join(bin, 'ledger.json'), ** })
    @artifacts = JSON.parse(output)
    [@artifacts, (JSON.parse(File.read(trace)) if File.exist?(trace))]
  end

  def teardown = cleanup_artifacts(@artifacts)

  def assert_refused(result, trace, reason)
    assert_equal 'setup_failure', result['failure_stage']
    refute result['attempted']
    assert_nil trace, 'the reviewer was launched'
    assert_includes result['reason'], reason
    refute_includes result.to_json, CANARY
  end
end

# Break caught: a reviewer receives an excluded file's contents through the diff, prompt, export, or a kept log.
class LocalReviewExclusionsTest < Minitest::Test
  include LocalReviewExclusionFixture

  [false, true].product([false, true], %w[claude codex]).each do |linked, modified, reviewer|
    name = [reviewer, linked ? 'linked_worktree' : 'standalone', modified ? 'modified' : 'unchanged'].join('_')
    define_method("test_#{name}_exclusion_holds") do
      change = modified ? { SECRET => "password: #{CANARY}-rotated\n" } : {}
      with_exclusions(linked:, change:) do |checkout, base, head, bin|
        fake_reviewers(bin, head)
        result, trace = review(checkout, base, head, bin, reviewer:)
        assert_hidden(result, trace, checkout, bin)
        assert_equal modified, result['coverage'].include?('Coverage gap: this change edits excluded files')
      end
    end
  end

  def test_claude_gets_only_file_tools
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      _, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_includes trace['args'].each_cons(2), ['--tools', 'Read,Grep,Glob']
    end
  end

  def test_codex_launches_with_the_checked_profile
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      arguments = review(checkout, base, head, bin).last['args']
      assert_includes arguments, 'default_permissions="shaka-local-review"'
      refute_includes arguments, 'read-only'
      assert_includes arguments.join, "#{File.realpath(checkout).to_json}=\"deny\""
    end
  end

  # Break caught: the change under review drops the exclusion that protects the file it edits.
  def test_the_change_cannot_remove_an_exclusion
    change = { '.agents/shaka/config.yml' => "review: {}\n", SECRET => "password: #{CANARY}-new\n" }
    with_exclusions(change:) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude', criteria_ref: base)
      assert_hidden(result, trace, checkout, bin)
    end
  end

  def test_a_directory_covers_its_files_and_a_misspelled_path_is_reported
    with_exclusions(paths: %w[config confg/secret.txt]) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
      assert_includes result['coverage'], 'match no tracked file, so they protect nothing: "confg/secret.txt"'
    end
  end

  # Break caught: only code review honors the list, and the finished-result checkpoint sends the file.
  def test_the_checkpoint_leaves_out_the_same_files
    with_exclusions(change: { SECRET => "password: #{CANARY}-rotated\n" }) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      trace = checkpoint(checkout, base, head, bin)
      refute_includes trace.to_json, CANARY
      assert_includes trace['prompt'], '+new_call'
      assert_includes trace['prompt'], 'This change also edits ["config/secret.txt"]'
      refute_includes trace['files'].keys, SECRET
    end
  end

  private

  def checkpoint(checkout, base, head, bin)
    content = File.join(bin, 'content.json')
    File.write(content, JSON.generate(CHECKPOINT_CONTENT))
    trace = File.join(bin, 'trace.json')
    output, = Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => bin, 'REVIEW_TRACE' => trace },
                             *COMMAND, 'post-implementation', 'run', '--root', checkout, '--base', base,
                             '--head', head, '--ref', base, '--content-file', content,
                             '--reviewer', 'anthropic/claude')
    assert_path_exists trace, output
    JSON.parse(File.read(trace))
  end

  def assert_hidden(result, trace, checkout, bin)
    assert_equal 'completed', result['status'], result['reason']
    assert_nothing_leaked(result, trace, bin)
    refute_includes trace['prompt'], File.realpath(checkout)
    assert_includes trace['prompt'], '+new_call'
    assert_equal "new_call\n", trace['files']['caller.rb']
    refute_includes trace['files'].keys, SECRET
  end

  def assert_nothing_leaked(result, trace, bin)
    kept = [result['report'], *Dir.glob(File.join(bin, 'ledger*'))].select { |path| File.file?(path) }
    assert_operator kept.size, :>, 1
    refute_includes [result.to_json, trace.to_json, *kept.map { |path| File.read(path) }].join, CANARY
  end
end

# Break caught: a review starts although Shaka cannot keep the excluded files from that reviewer.
class LocalReviewExclusionRefusalTest < Minitest::Test
  include LocalReviewExclusionFixture

  def test_a_reviewer_without_a_known_boundary_is_refused
    with_exclusions do |checkout, base, head, bin|
      fake_grok(bin, head)
      assert_refused(*review(checkout, base, head, bin, reviewer: 'grok', model: 'grok-4'), 'from xai/grok')
    end
  end

  { "0\n1\n" => 'can read the checkout', '' => 'could not read the source export', "x\n" => 'unexpected output' }
    .each do |opened, reason|
      define_method("test_codex_is_refused_when_its_sandbox_#{reason.tr(' ', '_')}") do
        with_exclusions do |checkout, base, head, bin|
          fake_reviewers(bin, head, opened:)
          assert_refused(*review(checkout, base, head, bin), reason)
        end
      end
    end

  def test_a_codex_without_permission_profiles_is_refused
    with_exclusions do |checkout, base, head, bin|
      write_executable(bin, 'codex', "#!/bin/sh\necho 'unexpected argument -P' >&2\nexit 2\n")
      assert_refused(*review(checkout, base, head, bin), 'sandbox check failed: unexpected argument -P')
    end
  end

  # Break caught: moving or copying the excluded file puts its contents in the diff under another name.
  { 'moved' => { SECRET => nil }, 'copied' => {} }.each do |name, removal|
    define_method("test_an_excluded_file_#{name}_to_another_path_is_refused") do
      contents = "#{"password: #{CANARY}\n" * 4}edited\n"
      with_exclusions(change: { 'notes.txt' => contents, **removal }) do |checkout, base, head, bin|
        fake_reviewers(bin, head)
        assert_refused(*review(checkout, base, head, bin, reviewer: 'claude'), 'moves or copies a file')
      end
    end
  end

  def test_an_excluded_instruction_file_is_refused
    with_exclusions(paths: ['AGENTS.md']) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result = review(checkout, base, head, bin, reviewer: 'claude', criteria_ref: base)
      assert_refused(*result, 'AGENTS.md holds review instructions')
    end
  end

  # Break caught: seam check accepts a list that every later review refuses.
  def test_settings_validation_refuses_a_malformed_list
    settings = { 'version' => 1, 'review' => { 'required' => 'none', 'local_excluded_paths' => ['/etc/x'] },
                 'merge' => { 'preference' => 'ask' } }
    error = assert_raises(Shaka::Error) do
      Shaka::RepositoryConfig.load(root: File.expand_path('..', __dir__), source: YAML.dump(settings),
                                   available_commands: [])
    end
    assert_includes error.message, 'review.local_excluded_paths entries'
  end

  def test_malformed_entries_are_refused
    ['config/secret.txt', [nil], ['/etc/x'], ['../x'], ['config/'], ['config/*.yml'], ['']].each do |value|
      assert_raises(Shaka::Error, value.inspect) { Shaka::RepositoryConfig::ExcludedPaths.from('local_excluded_paths' => value) }
    end
    assert_equal ['app/[id].ts'], Shaka::RepositoryConfig::ExcludedPaths.from('local_excluded_paths' => ['app/[id].ts'])
  end
end

# Runs the installed Codex sandbox, without a model, against fake files in the places a checkout can live.
class LocalReviewCodexSandboxTest < Minitest::Test
  include LocalReviewExclusionFixture

  def test_installed_codex_opens_the_export_and_not_the_checkout
    codex = ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |entry| File.join(entry, 'codex') }
               .find { |path| File.executable?(path) }
    skip 'codex is not installed' unless codex
    [nil, '/tmp'].each do |parent|
      with_temporary_parent(parent) { assert_confined(codex) }
    end
  end

  private

  # A fake model launch behind the real sandbox command, so only the boundary check is real.
  def assert_confined(codex)
    with_exclusions(linked: true) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      File.rename(File.join(bin, 'codex'), File.join(bin, 'fake-codex'))
      write_executable(bin, 'codex', "#!/bin/sh\n[ \"$1\" = sandbox ] && exec '#{codex}' \"$@\"\n" \
                                     "exec '#{File.join(bin, 'fake-codex')}' \"$@\"\n")
      result, = review(checkout, base, head, bin)
      skip result['reason'] if result['reason']&.include?('sandbox check failed')
      assert_equal 'completed', result['status'], result['reason']
    end
  end

  def with_temporary_parent(parent)
    original = ENV.fetch('TMPDIR', nil)
    ENV['TMPDIR'] = parent if parent
    yield
  ensure
    ENV['TMPDIR'] = original
  end
end
