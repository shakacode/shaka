# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require 'shaka/hosts/codex_wake'
require 'shaka/hosts/t3_code'
require 'shaka/publication/wip_details'
require 'shaka/task_start'

module T3CodeFixture
  UUID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
  DELEGATE = "thread:delegated-task:#{UUID}".freeze
  OUTER = { 'T3CODE_DESKTOP_HOST_SCOPE' => 'desktop', 'T3CODE_CLI_PATH' => '/example/t3code' }.freeze
  PROVIDERS = {
    'antigravity' => ['Antigravity', { 'ANTIGRAVITY_CONVERSATION_ID' => UUID, 'ANTIGRAVITY_CSRF_TOKEN' => '',
                                       'T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345', 'T3CODE_THREAD_ID' => UUID }],
    'codex' => ['Codex', { 'CODEX_THREAD_ID' => UUID, 'T3CODE_THREAD_ID' => DELEGATE }],
    'claude-code' => ['Claude Code', { 'CLAUDE_CODE_SESSION_ID' => UUID, 'T3CODE_THREAD_ID' => DELEGATE }],
    'cursor' => ['Cursor', { 'CURSOR_CONVERSATION_ID' => 'c' * 42 }]
  }.freeze

  def web_link(segment) = "https://app.t3.codes/threads/#{UUID}/#{segment}"

  def session(host, environment, thread: 'UNKNOWN', previous: {})
    Shaka::WipSession.new("UNKNOWN · #{host} · k7q2", thread, { environment:, previous: })
  end

  def codex_env = OUTER.merge(PROVIDERS.fetch('codex').last)
end

class T3CodeHostTest < Minitest::Test
  include T3CodeFixture

  def test_each_outer_marker_can_identify_t3_code_independently
    assert_equal Shaka::T3Code::MARKERS, Shaka::WipSession::T3_MARKERS
    markers = OUTER.merge('T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345', 'T3CODE_THREAD_ID' => DELEGATE)
    markers.each { |key, value| assert Shaka::T3Code.active?(key => value), key }
    refute Shaka::T3Code.active?(markers.transform_values { '' })
    refute Shaka::T3Code.active?('__CFBundleIdentifier' => 'com.t3tools.t3code', 'CODEX_THREAD_ID' => UUID)
  end
end

class T3CodeWipTest < Minitest::Test
  include T3CodeFixture

  def test_only_the_outer_label_is_available_for_each_provider
    PROVIDERS.each_value do |label, markers|
      environment = OUTER.merge(markers)
      fields = session('T3 Code', environment).dispositions
      assert_equal %w[available unavailable], fields.values_at('host', 'thread'), label
      [label, "T3 Code (#{label})", "T3 Code #{label}"].each do |host|
        assert_raises(Shaka::Error) { session(host, environment).dispositions }
      end
    end
  end

  def test_provider_links_are_refused_even_when_the_same_owner_published_a_codex_link_before
    previous = { 'owner' => 'UNKNOWN · Codex · k7q2', 'thread' => "codex://threads/#{UUID}" }
    assert_equal 'unavailable', session('T3 Code', codex_env, previous:).dispositions.fetch('thread')

    [previous.fetch('thread'), "t3-thread://v2/local/#{UUID}", "conversation://#{UUID}"].each do |link|
      error = assert_raises(Shaka::Error) { session('T3 Code', codex_env, thread: link).dispositions }
      assert_includes error.message, 'Publish UNKNOWN'
      refute_includes error.message, UUID
    end
  end

  def test_t3_antigravity_titles_preserve_punctuation_in_the_copy_block
    environment = OUTER.merge(PROVIDERS.fetch('antigravity').last)
    fields = Shaka::WipDetails::FIELDS.keys.to_h { |field| [field, 'UNKNOWN'] }
    fields['owner'] = 'UNKNOWN · T3 Code · k7q2'
    fields['task'] = 'SHAKA · Preserve this title'
    details = Shaka::WipDetails.new(fields, session: { environment: })

    assert_equal 'SHAKA · Preserve this title', details.chat_name
    assert_equal 'T3 Code', details.host
    assert_nil details.chat_link
  end

  def test_wip_session_works_during_mixed_revision_preview_without_t3_code_constant
    t3_code = Shaka.send(:remove_const, :T3Code)
    fields = session('T3 Code', codex_env).dispositions
    assert_equal %w[available unavailable], fields.values_at('host', 'thread')
    assert_equal 'available', session('Codex', { 'CODEX_THREAD_ID' => UUID }, thread: "codex://threads/#{UUID}")
      .dispositions.fetch('host')
  ensure
    Shaka.const_set(:T3Code, t3_code) if t3_code
  end

  # A preview loads this PR's renderer beside an installed T3Code that accepts no link.
  def test_an_older_t3_code_module_accepts_unknown_and_refuses_a_link
    t3_code = Shaka.send(:remove_const, :T3Code)
    Shaka.const_set(:T3Code, Module.new { def self.active?(_env) = true })
    assert_equal 'unavailable', session('T3 Code', codex_env).dispositions.fetch('thread')
    assert_raises(Shaka::Error) { session('T3 Code', codex_env, thread: web_link(UUID)).dispositions }
  ensure
    Shaka.send(:remove_const, :T3Code)
    Shaka.const_set(:T3Code, t3_code)
  end
end

class T3CodeWebLinkTest < Minitest::Test
  include T3CodeFixture

  def test_the_calling_threads_web_link_is_available_and_delegate_ids_are_encoded
    [[UUID, UUID], [DELEGATE, DELEGATE.gsub(':', '%3A')]].each do |id, segment|
      environment = OUTER.merge('T3CODE_THREAD_ID' => id)
      assert_equal 'available', session('T3 Code', environment, thread: web_link(segment)).dispositions.fetch('thread')
    end
  end

  # Some provider sessions carry only the outer markers, so nothing says which thread is calling.
  def test_without_a_calling_thread_id_only_unknown_is_accepted
    assert_equal 'unavailable', session('T3 Code', OUTER).dispositions.fetch('thread')
    assert_refused(web_link(UUID), environment: OUTER)
  end

  # A session that could not publish the earlier link itself may replace it with UNKNOWN.
  def test_a_same_owner_refresh_without_the_calling_thread_can_publish_unknown
    previous = { 'owner' => 'UNKNOWN · T3 Code · k7q2', 'thread' => web_link(UUID) }
    [OUTER, OUTER.merge('T3CODE_THREAD_ID' => 'another-thread')].each do |environment|
      assert_equal 'unavailable', session('T3 Code', environment, previous:).dispositions.fetch('thread')
    end
    cursor = PROVIDERS.fetch('cursor').last
    assert_equal 'unavailable', session('Cursor', cursor, previous:).dispositions.fetch('thread')
  end

  def test_only_a_t3_code_session_can_publish_a_t3_code_link
    { 'Cursor' => { 'CURSOR_CONVERSATION_ID' => UUID }, 'Claude Code' => { 'CLAUDE_CODE_SESSION_ID' => UUID },
      'UNKNOWN' => { 'HOME' => '/example' } }.each do |host, environment|
      error = assert_raises(Shaka::Error, host) { session(host, environment, thread: web_link(UUID)).dispositions }
      assert_includes error.message, 'Publish UNKNOWN'
      assert_raises(Shaka::Error, host) { Shaka::T3Code.check_wip!({ 'thread' => web_link(UUID) }, environment) }
      assert_nil Shaka::T3Code.check_wip!({ 'thread' => 'UNKNOWN' }, environment)
      assert_nil Shaka::T3Code.check_wip!({ 'thread' => 'Withheld' }, environment)
    end
  end

  def test_encoded_dot_segments_cannot_leave_the_thread_route
    ["https://app.t3.codes/threads/%2E%2E/#{UUID}", web_link('%2e%2e')].each { |link| assert_refused(link) }
  end

  def test_other_threads_and_malformed_web_links_are_refused
    valid = web_link(UUID)
    ['another-thread', "#{UUID}?prompt=run", "#{UUID}/", "#{UUID}\nx"].each { |part| assert_refused(web_link(part)) }
    [valid.sub('https', 'http'), valid.sub('t3.codes', 't3.codes.example.com'),
     "https://app.t3.codes/threads/#{UUID}", "t3code://threads/env/#{UUID}"].each { |link| assert_refused(link) }
  end

  def test_the_same_owner_cannot_drop_a_published_web_link_without_withholding_it
    previous = { 'owner' => 'UNKNOWN · T3 Code · k7q2', 'thread' => web_link(UUID) }
    environment = OUTER.merge('T3CODE_THREAD_ID' => UUID)
    error = assert_raises(Shaka::Error) { session('T3 Code', environment, previous:).dispositions }
    assert_includes error.message, 'collected earlier'
    withheld = Shaka::WipSession.new('UNKNOWN · T3 Code · k7q2', 'UNKNOWN',
                                     { environment:, previous:, disclosure: { 'thread' => 'withheld' } })
    assert_equal 'withheld', withheld.dispositions.fetch('thread')
  end

  private

  def assert_refused(link, environment: OUTER.merge('T3CODE_THREAD_ID' => UUID))
    error = assert_raises(Shaka::Error, link) { session('T3 Code', environment, thread: link).dispositions }
    assert_includes error.message, 'Publish UNKNOWN'
    refute_includes error.message, UUID
    assert_raises(Shaka::Error, link) { Shaka::T3Code.check_wip!({ 'thread' => link }, environment) }
  end
end

module T3CodeStartFixture
  FAKE_START_GH = <<~RUBY
    require 'json'
    raw = STDIN.read
    request = raw.strip.empty? ? {} : JSON.parse(raw)
    writes_path = File.join(ENV.fetch('HOME'), 'writes.json')
    writes = File.file?(writes_path) ? JSON.parse(File.read(writes_path)) : []
    case ARGV[1]
    when 'repos/owner/repo/issues/42' then puts JSON.generate('number' => 42, 'title' => 'Task')
    when 'user' then puts JSON.generate('login' => 'author')
    when 'markdown' then puts JSON.generate('<table></table>' * 10)
    when %r{\\Arepos/owner/repo/issues/42/comments}
      if ARGV.include?('POST')
        writes << { 'method' => 'POST', 'body' => request.fetch('body') }
        File.write(writes_path, JSON.generate(writes))
        puts JSON.generate(request.merge('id' => 9))
      else
        comments = writes.empty? ? [] : [{ 'id' => 9, 'user' => { 'login' => 'author' }, 'body' => writes.last.fetch('body') }]
        puts JSON.generate(comments)
      end
    when 'repos/owner/repo/issues/comments/9'
      writes << { 'method' => 'PATCH', 'body' => request.fetch('body') }
      File.write(writes_path, JSON.generate(writes))
      puts JSON.generate(request.merge('id' => 9))
    else abort "unexpected gh request: \#{ARGV.inspect}"
    end
  RUBY

  private

  def run_start_once(dir, content, env)
    _out, err, status = run_start_cli(dir, content, env)
    assert_predicate status, :success?, err
    JSON.parse(File.read(File.join(dir, 'writes.json')))
  end

  def run_start_twice(dir, content, env)
    run_start_once(dir, content, env)
    run_start_once(dir, content.merge('summary' => 'Resumed.'), env)
  end

  def write_methods(writes) = writes.map { |entry| entry.fetch('method') }

  def start_content(thread, owner: 'UNKNOWN · T3 Code · k7q2')
    wip = Shaka::WipDetails::FIELDS.keys.to_h { |field| [field, 'UNKNOWN'] }
                                   .merge('owner' => owner, 'thread' => thread)
    { 'identity' => { 'agent' => 'Codex' }, 'summary' => 'Started work.', 'wip' => wip }
  end

  def run_start_cli(dir, content, environment)
    write_fake_start_gh(dir)
    path = File.join(dir, 'start.json')
    File.write(path, JSON.generate(content))
    env = SESSION_ENV_CLEARED.merge(environment, 'HOME' => dir, 'PATH' => "#{dir}:#{ENV.fetch('PATH')}")
    Open3.capture3(env, *SHAKA_COMMAND, 'start', 'owner/repo', '42',
                   '--root', File.expand_path('..', __dir__), '--ref', 'HEAD', '--content-file', path)
  end

  def write_fake_start_gh(dir)
    gh = File.join(dir, 'gh')
    return if File.exist?(gh)

    File.write(gh, "#!#{RbConfig.ruby}\n#{FAKE_START_GH}")
    FileUtils.chmod(0o755, gh)
  end
end

class T3CodeStartCliTest < Minitest::Test
  include T3CodeFixture
  include T3CodeStartFixture

  def test_issue_start_refuses_an_in_app_link_in_t3_code_before_github
    content = start_content("t3-thread://v2/local/#{UUID}")
    error = assert_raises(Shaka::Error) { Shaka::TaskStart.compose(content, environment: codex_env) }
    assert_includes error.message, 'Publish UNKNOWN'

    Dir.mktmpdir do |dir|
      _out, err, status = run_start_cli(dir, content, codex_env.merge('SHAKA_MACHINE_ALIAS' => 'm5'))
      refute_predicate status, :success?
      assert_includes err, 'Publish UNKNOWN'
      refute_path_exists File.join(dir, 'writes.json')
    end
  end

  def test_issue_start_publishes_the_calling_threads_web_link
    link = "https://app.t3.codes/threads/#{UUID}/#{UUID}"
    Dir.mktmpdir do |dir|
      writes = run_start_once(dir, start_content(link), OUTER.merge('T3CODE_THREAD_ID' => UUID))
      assert_includes writes.first.fetch('body'), "| Chat link | #{link} |"
    end
  end

  def test_issue_start_from_another_host_refuses_a_t3_code_link_before_github
    Dir.mktmpdir do |dir|
      content = start_content(web_link(UUID), owner: 'UNKNOWN · Cursor · k7q2')
      _out, err, status = run_start_cli(dir, content, 'CURSOR_CONVERSATION_ID' => UUID)
      refute_predicate status, :success?
      assert_includes err, 'Publish UNKNOWN'
      refute_path_exists File.join(dir, 'writes.json')
    end
  end

  def test_t3_issue_start_refuses_an_inner_host_even_without_a_link
    content = start_content('UNKNOWN', owner: 'UNKNOWN · Claude Code · k7q2')
    env = OUTER.merge(PROVIDERS.fetch('claude-code').last)
    assert_raises(Shaka::Error) { Shaka::TaskStart.compose(content, environment: env) }
  end

  def test_t3_issue_start_allows_omitted_alias_and_retries_in_place
    env = codex_env.merge('SHAKA_MACHINE_ALIAS' => 'm5')
    Dir.mktmpdir do |dir|
      writes = run_start_twice(dir, start_content('UNKNOWN'), env)
      assert_equal %w[POST PATCH], write_methods(writes)
      assert_includes writes.last.fetch('body'), '| Chat link | Not available |'
      assert_includes writes.last.fetch('body'), 'Resumed.'
    end
  end

  def test_standalone_codex_issue_start_still_allows_unknown_chat_link
    content = start_content('UNKNOWN', owner: 'UNKNOWN · Codex · k7q2')
    assert_includes Shaka::TaskStart.compose(content), '| Chat link | Not available |'

    Dir.mktmpdir do |dir|
      writes = run_start_once(dir, content, 'CODEX_THREAD_ID' => UUID, 'SHAKA_MACHINE_ALIAS' => 'm5')
      assert_equal ['POST'], write_methods(writes)
      assert_includes writes.first.fetch('body'), '| Chat link | Not available |'
    end
  end
end

class T3CodeHandoffTest < Minitest::Test
  include T3CodeFixture

  def test_codex_in_t3_still_requires_native_codex_wake_evidence_for_woken_by
    environment = OUTER.merge(PROVIDERS.fetch('codex').last)
    error = assert_raises(Shaka::Error) do
      Shaka::CodexWake.check({ woken_by: 'T3 Code watch_pull_request' }, 'owner/repo', 42, environment:)
    end
    assert_includes error.message, '--codex-wake'
  end

  def test_shaka_work_clears_t3_markers_for_standalone_launches
    %w[codex antigravity opencode].each do |host|
      Dir.mktmpdir do |directory|
        capture = run_work_from_t3(directory, host:)
        assert_equal Shaka::T3Code::MARKERS.to_h { |key| [key, nil] }, capture.slice(*Shaka::T3Code::MARKERS), host
        assert_equal 'true', capture['OPENCODE_DISABLE_PROJECT_CONFIG'] if host == 'opencode'
      end
    end
  end

  private

  def run_work_from_t3(directory, host:)
    target, bin, capture = prepare_work_fixture(directory)
    env = OUTER.merge('T3CODE_THREAD_ID' => DELEGATE, 'T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345',
                      'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'CAPTURE' => capture)
    _out, err, status = Open3.capture3(env, *SHAKA_COMMAND, 'work', '--host', host, '--repo', target, 'Fix it')
    assert_predicate status, :success?, err
    JSON.parse(File.read(capture))
  end

  def prepare_work_fixture(directory)
    target = File.join(directory, 'repo')
    bin = File.join(directory, 'bin')
    FileUtils.mkdir_p([target, bin])
    Open3.capture3(TEST_GIT, 'init', '--quiet', target)
    %w[codex agy opencode].each { |binary| write_fake_launcher(File.join(bin, binary)) }
    [target, bin, File.join(directory, 'env.json')]
  end

  def write_fake_launcher(path)
    File.write(path, <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      keys = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT OPENCODE_DISABLE_PROJECT_CONFIG]
      File.write(ENV.fetch('CAPTURE'), JSON.generate(keys.to_h { |k| [k, ENV[k]] }))
    RUBY
    FileUtils.chmod(0o755, path)
  end
end

class T3CodeDoctorTest < Minitest::Test
  include DoctorHelper
  include T3CodeFixture

  def test_reports_outer_host_and_checks_inner_usage_for_each_provider
    PROVIDERS.each do |host, (_, markers)|
      report = detected_report(markers)

      assert_includes report, "host #{host} (detected) · T3 Code · root"
      assert_includes report, "1 openable #{host} source(s)"
    end
  end

  def test_standalone_context_keeps_its_original_shape
    report, = doctor(host: 'codex', environment: { 'CODEX_THREAD_ID' => UUID })

    assert_includes report, 'host codex · root'
    refute_includes report, 'T3 Code'
  end

  private

  def detected_report(markers)
    environment = SESSION_ENV_CLEARED.merge('ANTIGRAVITY_CONVERSATION_ID' => nil).merge(OUTER, markers)
    original = environment.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    ENV.update(environment)
    doctor(host: nil, environment: ENV, cursor_stop_hook: true).first
  ensure
    ENV.update(original)
  end
end
