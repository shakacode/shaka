# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'shaka/hosts/antigravity_towers'

# Minimal loopback HTTP server exercising AntigravityTowers over real TCP sockets.
class FakeTowerConversationServer
  attr_reader :port, :requests

  def initialize(conversations: {}, pages: nil, csrf: 'secret-csrf-xyz',
                 update_status: 200, readback_override: nil)
    @conversations = conversations.transform_values { |value| Marshal.load(Marshal.dump(value)) }
    @pages = pages
    @csrf = csrf
    @update_status = update_status
    @readback_override = readback_override
    @requests = []
    @server = TCPServer.new('127.0.0.1', 0)
    @port = @server.addr[1]
    @thread = Thread.new { serve_loop }
  end

  def close
    @server.close unless @server.closed?
    @thread.join(2)
  end

  private

  def serve_loop
    loop { handle(@server.accept) }
  rescue IOError, Errno::EBADF
    nil
  end

  def handle(socket)
    request = read_request(socket)
    return unless request

    @requests << request
    code, body = route(request)
    write_response(socket, code, body)
  ensure
    socket.close unless socket.closed?
  end

  def read_request(socket)
    line = socket.gets
    return nil unless line

    method, path = line.split(' ', 3)
    headers = read_headers(socket)
    body = socket.read(headers['content-length'].to_i)
    { method:, path:, headers:, body: }
  end

  def read_headers(socket)
    headers = {}
    while (line = socket.gets) && line != "\r\n"
      key, value = line.split(':', 2)
      headers[key.downcase] = value.to_s.strip
    end
    headers
  end

  def route(request)
    return [401, { 'code' => 'unauthenticated' }] unless request[:headers]['x-codeium-csrf-token'] == @csrf

    dispatch(request[:path], JSON.parse(request[:body]))
  end

  def dispatch(path, payload)
    case path
    when %r{/GetConversation\z} then handle_get(payload)
    when %r{/ListConversations\z} then handle_list(payload)
    when %r{/UpdateConversation\z} then handle_update(payload)
    when %r{/CreateConversation\z} then handle_create(payload)
    else [404, { 'code' => 'not_found' }]
    end
  end

  def handle_get(payload)
    conv = @conversations[payload['conversationId']]
    conv ? [200, conv] : [404, { 'code' => 'not_found' }]
  end

  def handle_list(payload)
    return [200, @pages.fetch(payload['pageToken'].to_s)] if @pages

    list = @conversations.values
    project = payload['projectId']
    list = list.select { |c| c.dig('metadata', 'projectId') == project } if project
    [200, { 'conversations' => list }]
  end

  def handle_update(payload)
    return [@update_status, { 'code' => 'permission_denied' }] unless @update_status == 200

    conv = @conversations[payload['conversationId']]
    return [404, { 'code' => 'not_found' }] unless conv

    updated = payload.fetch('annotations')
    updated = updated.merge(@readback_override) if @readback_override
    conv['annotations'] = updated
    [200, nil]
  end

  def handle_create(payload)
    prompt = payload['prompt']
    return [400, { 'code' => 'invalid_argument' }] unless valid_prompt_items?(prompt)

    id = 'conv-created-99'
    conv = { 'id' => id, 'metadata' => { 'projectId' => payload['projectId'], 'tags' => payload['tags'] || [] },
             'annotations' => { 'title' => payload['title'] }.compact,
             'state' => { 'runState' => 'RUN_STATE_RUNNING', 'summary' => prompt&.first&.fetch('text', nil) } }
    @conversations[id] = conv
    [200, { 'conversation' => conv }]
  end

  def valid_prompt_items?(prompt)
    prompt.nil? || (prompt.is_a?(Array) && prompt.all? { |item| item.is_a?(Hash) && item['text'].is_a?(String) })
  end

  def write_response(socket, code, payload)
    body = payload.nil? ? '' : JSON.generate(payload)
    socket.write("HTTP/1.1 #{code} OK\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
  end
end

module AntigravityTowersTestSupport
  CSRF = 'secret-csrf-xyz'
  SELF_ID = 'conv-self-01'
  PROJECT_ID = 'proj-shaka-01'
  SCRIPT = File.expand_path('../skills/shaka/scripts/antigravity-towers', __dir__)

  def conversation(id, attrs = {})
    annotations = (attrs[:extra] || {}).merge('pinned' => attrs.fetch(:pinned, false),
                                              'archived' => attrs.fetch(:archived, false),
                                              'title' => attrs[:title], 'tags' => attrs[:ann_tags]).compact
    { 'id' => id, 'metadata' => { 'projectId' => attrs.fetch(:project_id, PROJECT_ID),
                                  'tags' => attrs.fetch(:meta_tags, []) },
      'annotations' => annotations, 'state' => { 'runState' => 'RUN_STATE_IDLE', 'summary' => 'hi' } }
  end

  def with_server(**)
    server = FakeTowerConversationServer.new(**)
    env = { 'ANTIGRAVITY_LS_ADDRESS' => "127.0.0.1:#{server.port}", 'ANTIGRAVITY_CSRF_TOKEN' => CSRF,
            'ANTIGRAVITY_CONVERSATION_ID' => SELF_ID, 'ANTIGRAVITY_PROJECT_ID' => PROJECT_ID }
    yield server, env
  ensure
    server&.close
  end

  def run_cli(argv, env:)
    out = StringIO.new
    status = Shaka::AntigravityTowers.run(argv, env:, stdout: out)
    [status, JSON.parse(out.string)]
  end

  def write_temp_file(dir, name, content)
    path = File.join(dir, name)
    File.write(path, content)
    path
  end
end

class AntigravityTowersActionsTest < Minitest::Test
  include AntigravityTowersTestSupport

  def test_get_returns_normalized_conversation_with_deep_link_and_merged_tags
    convs = { SELF_ID => conversation(SELF_ID, title: 'MCT — Shaka', pinned: true,
                                               meta_tags: ['shaka'], ann_tags: %w[shaka-mct shaka]) }
    with_server(conversations: convs) do |_server, env|
      status, parsed = run_cli(['get'], env:)
      assert_equal 0, status
      conv = parsed.fetch('conversation')
      assert_equal "conversation://#{SELF_ID}", conv['link']
      assert_equal %w[shaka shaka-mct], conv['tags']
      assert conv['pinned']
    end
  end

  def test_list_paginates_all_pages_drops_archived_and_filters_merged_tags
    with_server(pages: paginated_fixtures) do |_server, env|
      status, all = run_cli(['list'], env:)
      assert_equal 0, status
      assert_equal 2, all['pages_read']
      assert_equal [SELF_ID, 'conv-rct-02'], ids_of(all)
      _, filtered = run_cli(%w[list --tag shaka-mct], env:)
      assert_equal [SELF_ID], ids_of(filtered)
    end
  end

  def test_list_detects_pagination_cycle_as_incomplete_error
    pages = { '' => { 'conversations' => [], 'nextPageToken' => 'loop' },
              'loop' => { 'conversations' => [], 'nextPageToken' => 'loop' } }
    with_server(pages:) do |_server, env|
      status, parsed = run_cli(['list'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'error', 'reason' => 'pagination_incomplete' }, parsed)
    end
  end

  def test_list_fails_closed_when_any_entry_or_nested_ownership_field_is_malformed
    malformed_pages.each do |pages|
      with_server(pages:) do |server, env|
        status, parsed = run_cli(['list'], env:)
        assert_equal 1, status
        assert_equal({ 'status' => 'error', 'reason' => 'invalid_response' }, parsed)
        assert_equal 1, server.requests.length if pages.dig('', 'nextPageToken') == 123
      end
    end
  end

  private

  def malformed_pages
    self_conv = conversation(SELF_ID)
    [{ '' => { 'error' => 'denied' } }, { '' => {} },
     { '' => { 'conversations' => [self_conv], 'nextPageToken' => 'p2' }, 'p2' => { 'status' => 'unavailable' } },
     { '' => { 'conversations' => [self_conv, { 'id' => 'bad', 'annotations' => 'oops' }] } },
     { '' => { 'conversations' => [self_conv, { 'id' => 'c2', 'annotations' => { 'tags' => 'bad' } }] } },
     { '' => { 'conversations' => [], 'nextPageToken' => 123 }, '123' => { 'conversations' => [self_conv] } },
     { '' => { 'conversations' => [self_conv, conversation('c3', archived: true)], 'nextPageToken' => 'p2' },
       'p2' => { 'conversations' => [conversation('c3', archived: false, ann_tags: ['shaka-mct'])] } }]
  end

  def paginated_fixtures
    c1 = conversation(SELF_ID, title: 'MCT — Shaka', meta_tags: ['shaka'], ann_tags: ['shaka-mct'])
    c1_reordered = conversation(SELF_ID, title: 'MCT — Shaka', meta_tags: ['shaka-mct'], ann_tags: ['shaka'])
    c2 = conversation('conv-rct-02', title: 'SHAKA RCT — Shaka', meta_tags: ['shaka-rct'])
    c3 = conversation('conv-old-03', title: 'Old RCT — Shaka', archived: true, ann_tags: ['shaka-rct'])
    { '' => { 'conversations' => [c1], 'nextPageToken' => 'p2' },
      'p2' => { 'conversations' => [c1_reordered, c2, c3], 'nextPageToken' => '' } }
  end

  def ids_of(result) = result['conversations'].map { |item| item['id'] }
end

class AntigravityTowersMutationTest < Minitest::Test
  include AntigravityTowersTestSupport

  def test_create_rejects_blank_prompt_file
    with_server(conversations: {}) do |_server, env|
      Dir.mktmpdir do |dir|
        blank = write_temp_file(dir, 'prompt.txt', "   \n")
        status, parsed = run_cli(['create', '--prompt-file', blank], env:)
        assert_equal 1, status
        assert_equal({ 'status' => 'error', 'reason' => 'invalid_prompt' }, parsed)
      end
    end
  end

  def test_stamp_preserves_existing_annotations_pins_tags_and_verifies_readback
    convs = { SELF_ID => conversation(SELF_ID, title: 'Draft', ann_tags: ['keep'], extra: { 'starred' => true }) }
    with_server(conversations: convs) do |server, env|
      Dir.mktmpdir do |dir|
        title_file = write_temp_file(dir, 'title.txt', "SHAKA RCT — Shaka\n")
        status, parsed = run_cli(['stamp', '--title-file', title_file, '--pin', '--tag', 'shaka-rct'], env:)
        assert_equal 0, status
        assert_stamped(parsed.fetch('conversation'), server)
      end
    end
  end

  def test_stamp_reports_readback_mismatch_and_rejects_multiline_title
    server_opts = { conversations: { SELF_ID => conversation(SELF_ID) }, readback_override: { 'pinned' => false } }
    with_server(**server_opts) do |_, env|
      Dir.mktmpdir do |dir|
        title_file = write_temp_file(dir, 'title.txt', 'MCT — Shaka')
        assert_equal [1, 'readback_mismatch'], stamp_reason(env, title_file, '--pin')
        write_temp_file(dir, 'title.txt', "Line 1\nLine 2")
        assert_equal [1, 'invalid_title'], stamp_reason(env, title_file)
      end
    end
  end

  def test_create_reads_prompt_and_title_files_and_returns_deep_link
    with_server(conversations: {}) do |server, env|
      status, parsed = create_with_files(env)
      assert_equal 0, status
      assert_equal 'conversation://conv-created-99', parsed.dig('conversation', 'link')
      sent = JSON.parse(server.requests.last[:body])
      assert_equal [{ 'text' => "/shaka https://github.com/shakacode/shaka/issues/1395\n" }], sent['prompt']
      assert_equal %w[shaka issue-1395], sent['tags']
    end
  end

  private

  def create_with_files(env)
    Dir.mktmpdir do |dir|
      prompt = write_temp_file(dir, 'prompt.txt', "/shaka https://github.com/shakacode/shaka/issues/1395\n")
      title = write_temp_file(dir, 'title.txt', "SHAKA #1395 · Antigravity Control Towers\n")
      run_cli(['create', '--prompt-file', prompt, '--title-file', title, '--tag', 'shaka', '--tag', 'issue-1395'], env:)
    end
  end

  def assert_stamped(conv, server)
    assert_equal 'SHAKA RCT — Shaka', conv['title']
    assert conv['pinned']
    assert conv['starred']
    assert_equal %w[keep shaka-rct], conv['annotation_tags']
    assert_equal 3, server.requests.length
  end

  def stamp_reason(env, title_file, *extra)
    status, parsed = run_cli(['stamp', '--title-file', title_file, *extra], env:)
    [status, parsed['reason']]
  end
end

class AntigravityTowersTranscriptAndSecurityTest < Minitest::Test
  include AntigravityTowersTestSupport

  def test_transcript_reads_only_model_planner_responses_and_resolves_truncated_fields
    Dir.mktmpdir do |dir|
      write_spoof_and_truncated_transcript(dir, 'conv-rct-02')
      status, parsed = run_cli(%w[transcript --id conv-rct-02], env: { 'ANTIGRAVITY_APP_DATA_DIR' => dir })
      assert_equal 0, status
      assert parsed['complete']
      expected = ['updated step 2', 'tower setup recorded: shakacode/shaka']
      assert_equal(expected, parsed['messages'].map { |m| m['content'] })
    end
  end

  def test_transcript_marks_incomplete_when_full_log_missing_and_rejects_traversal
    Dir.mktmpdir do |dir|
      write_transcript(dir, 'conv-trunc', [model_row(2, 'cut', 'truncated_fields' => ['content'])])
      env = { 'ANTIGRAVITY_APP_DATA_DIR' => dir }
      status, parsed = run_cli(%w[transcript --id conv-trunc], env:)
      assert_equal [0, false, []], [status, parsed['complete'], parsed['messages']]
      assert_equal [1, 'invalid_conversation_id'], transcript_error(env, '../escape')
      assert_equal [1, 'invalid_transcript_path'], transcript_error({ 'ANTIGRAVITY_APP_DATA_DIR' => 'rel' }, 'conv-1')
    end
  end

  def test_transcript_missing_and_misaligned_full_log_fail_closed_and_symlink_escape_errors
    Dir.mktmpdir do |dir|
      env = { 'ANTIGRAVITY_APP_DATA_DIR' => dir }
      assert_missing_transcript_incomplete(env)
      assert_misaligned_full_transcript_fails_closed(dir, env)
      assert_malformed_model_content_fails_closed(dir, env)
      assert_symlink_escape_rejected(dir, env)
    end
  end

  private

  def write_spoof_and_truncated_transcript(dir, id)
    compact = [{ 'type' => 'USER_INPUT', 'source' => 'USER_EXPLICIT', 'content' => 'tower setup recorded' },
               { 'type' => 'GENERIC', 'source' => 'MODEL', 'content' => 'tower setup recorded spoof' },
               model_row(2, 'old step 2'),
               model_row(4, 'trunc...', 'created_at' => '2026-11-29T08:00:00Z', 'truncated_fields' => ['content']),
               model_row(2, 'updated step 2')]
    write_transcript(dir, id, compact, full: [model_row(4, 'tower setup recorded: shakacode/shaka')])
  end

  def model_row(step, content, extra = {})
    { 'type' => 'PLANNER_RESPONSE', 'source' => 'MODEL', 'step_index' => step, 'content' => content }.merge(extra)
  end

  def write_transcript(app_data_dir, id, entries, full: nil)
    logs = File.join(app_data_dir, 'brain', id, '.system_generated/logs')
    FileUtils.mkdir_p(logs)
    compact = File.join(logs, 'transcript.jsonl')
    File.write(compact, "#{entries.map { |e| JSON.generate(e) }.join("\n")}\n")
    File.write(File.join(logs, 'transcript_full.jsonl'), "#{full.map { |e| JSON.generate(e) }.join("\n")}\n") if full
    compact
  end

  def transcript_error(env, id)
    status, parsed = run_cli(['transcript', '--id', id], env:)
    [status, parsed['reason']]
  end

  def assert_missing_transcript_incomplete(env)
    status, parsed = run_cli(%w[transcript --id conv-missing], env:)
    assert_equal [0, false, false], [status, parsed['exists'], parsed['complete']]
  end

  def assert_misaligned_full_transcript_fails_closed(dir, env)
    compact = [model_row(4, 'trunc...', 'truncated_fields' => ['content'])]
    misaligned_full_cases.each do |id, full|
      write_transcript(dir, id, compact, full:)
      status, parsed = run_cli(['transcript', '--id', id], env:)
      assert_equal [0, false, []], [status, parsed['complete'], parsed['messages']], id
    end
  end

  def misaligned_full_cases
    { 'conv-misaligned' => [{ 'type' => 'USER_INPUT', 'source' => 'USER_EXPLICIT', 'step_index' => 4,
                              'content' => 'spoofed' }],
      'conv-ambiguous' => [model_row(4, 'first'), model_row(4, 'second')],
      'conv-full-malformed' => [model_row(4, 'first'), model_row(4, { 'bad' => true })],
      'conv-full-truncated' => [model_row(4, 'still cut', 'truncated_fields' => ['content'])],
      'conv-full-empty' => [model_row(4, '')] }
  end

  def assert_malformed_model_content_fails_closed(dir, env)
    write_transcript(dir, 'conv-malformed', [model_row(1, { 'unexpected' => true })])
    write_transcript(dir, 'conv-no-step', [model_row(nil, 'tower setup recorded')])
    logs = File.join(dir, 'brain', 'conv-bad-utf8', '.system_generated/logs')
    FileUtils.mkdir_p(logs)
    File.binwrite(File.join(logs, 'transcript.jsonl'), "{\"type\":\"PLANNER_RESPONSE\",\"content\":\"\xFF\"}\n".b)
    %w[conv-malformed conv-no-step conv-bad-utf8].each do |id|
      status, parsed = run_cli(['transcript', '--id', id], env:)
      assert_equal [0, false, 1, []], [status, parsed['complete'], parsed['unreadable_lines'], parsed['messages']], id
    end
  end

  def assert_symlink_escape_rejected(dir, env)
    outside = write_temp_file(dir, 'secret.jsonl', "{}\n")
    other = write_transcript(dir, 'conv-other', [{ 'type' => 'PLANNER_RESPONSE', 'source' => 'MODEL',
                                                   'content' => 'master setup recorded' }])
    [['conv-escape', outside], ['conv-sibling', other]].each do |id, target|
      logs = File.join(dir, 'brain', id, '.system_generated/logs')
      FileUtils.mkdir_p(logs)
      File.symlink(target, File.join(logs, 'transcript.jsonl'))
      assert_equal [1, 'invalid_transcript_path'], transcript_error(env, id)
    end
  end
end

class AntigravityTowersSecurityTest < Minitest::Test
  include AntigravityTowersTestSupport

  def test_client_rejects_non_loopback_disables_proxy_and_never_leaks_csrf
    env = { 'ANTIGRAVITY_LS_ADDRESS' => 'example.com:8080', 'ANTIGRAVITY_CSRF_TOKEN' => CSRF,
            'ANTIGRAVITY_CONVERSATION_ID' => SELF_ID }
    status, parsed = run_cli(['get'], env:)
    assert_equal 1, status
    assert_equal 'non_loopback_address', parsed['reason']
    refute_includes JSON.generate(parsed), CSRF
    client = Shaka::AntigravityTowers::Client.new(URI.parse('http://127.0.0.1:4242'), CSRF, SELF_ID)
    assert_nil client.build_http('127.0.0.1').proxy_address
  end

  def test_launcher_ignores_rubylib_and_bypasses_http_proxy
    skip 'The launcher is a POSIX shell script' if Gem.win_platform?

    with_server(conversations: { SELF_ID => conversation(SELF_ID, title: 'MCT — Shaka') }) do |_server, env|
      with_rubylib_and_proxy(env) do |proxied, hits|
        out, err, status = Open3.capture3(proxied, SCRIPT, 'get')
        assert_predicate status, :success?, err
        assert_equal 'MCT — Shaka', JSON.parse(out).dig('conversation', 'title')
        assert_empty hits
      end
    end
  end

  private

  def with_rubylib_and_proxy(env)
    Dir.mktmpdir do |lib_dir|
      File.write(File.join(lib_dir, 'json.rb'), "raise 'RUBYLIB sentinel'\n")
      with_proxy_spy do |port, hits|
        yield env.merge('RUBYLIB' => lib_dir, 'HTTP_PROXY' => "http://127.0.0.1:#{port}"), hits
      end
    end
  end

  def with_proxy_spy
    proxy = TCPServer.new('127.0.0.1', 0)
    hits = []
    thread = Thread.new { accept_proxy_hits(proxy, hits) }
    yield proxy.addr[1], hits
  ensure
    proxy&.close
    thread&.join(1)
  end

  def accept_proxy_hits(proxy, hits)
    loop { hits << proxy.accept.close }
  rescue IOError, Errno::EBADF
    nil
  end
end
