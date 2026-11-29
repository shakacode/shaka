# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'shaka/hosts/antigravity_chat_name'

# Minimal loopback HTTP server for exercising AntigravityChatName over real TCP sockets.
class FakeConversationServer
  attr_reader :port, :requests

  def initialize(annotations: {}, csrf: 'secret-token-xyz', status: 200, readback_title: nil, raw_response: nil)
    @annotations = annotations.dup
    @csrf = csrf
    @status = status
    @readback_title = readback_title
    @raw_response = raw_response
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
    loop do
      socket = @server.accept
      handle(socket)
    end
  rescue IOError, Errno::EBADF
    nil
  end

  def handle(socket)
    request = read_request(socket)
    return unless request

    @requests << request
    return socket.write(@raw_response) if @raw_response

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
    return [@status, { 'code' => 'error' }] unless @status == 200

    dispatch(request[:path], JSON.parse(request[:body]))
  end

  def dispatch(path, payload)
    if path.end_with?('/UpdateConversation')
      @annotations = payload.fetch('annotations')
      @annotations = @annotations.merge('title' => @readback_title) if @readback_title
    end
    [200, { 'id' => payload['conversationId'], 'annotations' => @annotations, 'state' => { 'summary' => 'prompt' } }]
  end

  def write_response(socket, code, payload)
    json = JSON.generate(payload)
    socket.write("HTTP/1.1 #{code} OK\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{json.bytesize}\r\nConnection: close\r\n\r\n#{json}")
  end
end

module AntigravityChatNameTestSupport
  SCRIPT = File.expand_path('../skills/shaka/scripts/antigravity-chat-name', __dir__)
  CSRF = 'secret-csrf-token-do-not-leak'

  def with_server(**)
    server = FakeConversationServer.new(csrf: CSRF, **)
    env = {
      'ANTIGRAVITY_LS_ADDRESS' => "127.0.0.1:#{server.port}",
      'ANTIGRAVITY_CSRF_TOKEN' => CSRF,
      'ANTIGRAVITY_CONVERSATION_ID' => 'conv-1392'
    }
    yield server, env
  ensure
    server&.close
  end

  def run_cli_json(argv, env:)
    status, raw = run_cli(argv, env:)
    [status, JSON.parse(raw)]
  end

  def run_cli(argv, env:)
    stdout = StringIO.new
    status = Shaka::AntigravityChatName.run(argv, env:, stdout:)
    [status, stdout.string]
  end

  def run_with_title_file(env, content, previous: nil)
    Dir.mktmpdir do |dir|
      argv = ['--title-file', write_temp_file(dir, 'title.txt', content)]
      argv += ['--previous-file', write_temp_file(dir, 'prev.txt', previous)] if previous
      run_cli_json(argv, env:)
    end
  end

  def write_temp_file(dir, name, content)
    path = File.join(dir, name)
    File.binwrite(path, content)
    path
  end
end

class AntigravityChatNameTest < Minitest::Test
  include AntigravityChatNameTestSupport

  def test_renames_untitled_conversation_and_merges_annotations_with_special_chars
    with_server(annotations: { 'pinned' => true }) do |server, env|
      title = 'SHAKA #1392 · Rename "Antigravity" \\ chats'
      status, parsed = run_with_title_file(env, "#{title}\n")

      assert_equal 0, status
      assert_equal({ 'status' => 'renamed', 'title' => title }, parsed)
      assert_update_request(server, { 'pinned' => true, 'title' => title })
    end
  end

  def test_preserves_existing_title_without_previous_or_with_mismatched_previous
    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      status, parsed = run_with_title_file(env, 'SHAKA #1392 · New title')
      assert_equal 0, status
      assert_equal({ 'status' => 'preserved', 'title' => 'User title' }, parsed)

      status, parsed = run_with_title_file(env, 'SHAKA #1392 · New title', previous: 'SHAKA #1392 · Other')
      assert_equal 0, status
      assert_equal({ 'status' => 'preserved', 'title' => 'User title' }, parsed)
      assert(server.requests.all? { it[:path].end_with?('/GetConversation') })
    end
  end

  def test_updates_title_through_script_with_disable_gems_and_matching_previous
    with_server(annotations: { 'title' => 'SHAKA #1392 · Intake title', 'pinned' => true }) do |server, env|
      out, status = run_script_with_files(env, 'SHAKA PR #1400 · PR title', 'SHAKA #1392 · Intake title')

      assert_predicate status, :success?
      assert_equal({ 'status' => 'renamed', 'title' => 'SHAKA PR #1400 · PR title' }, JSON.parse(out))
      assert_update_request(server, { 'pinned' => true, 'title' => 'SHAKA PR #1400 · PR title' })
    end
  end

  def test_get_reads_current_title_and_bypasses_http_proxy
    with_server(annotations: { 'title' => 'SHAKA #1392 · Current' }) do |_server, env|
      proxied = env.merge('HTTP_PROXY' => 'http://127.0.0.1:1', 'http_proxy' => 'http://127.0.0.1:1')
      status, parsed = run_cli_json(['--get'], env: proxied)

      assert_equal 0, status
      assert_equal({ 'status' => 'ok', 'title' => 'SHAKA #1392 · Current' }, parsed)
    end
  end

  private

  def assert_update_request(server, expected_annotations)
    assert_equal 3, server.requests.length
    assert_equal expected_annotations, JSON.parse(server.requests[1][:body])['annotations']
    assert_equal CSRF, server.requests[1][:headers]['x-codeium-csrf-token']
  end

  def run_script_with_files(env, title, previous)
    Dir.mktmpdir do |dir|
      title_file = write_temp_file(dir, 'title.txt', "#{title}\n")
      prev_file = write_temp_file(dir, 'prev.txt', "#{previous}\n")
      isolated = env.merge('RUBYOPT' => '-rnonexistent_shaka_test_gem',
                           'LC_ALL' => nil, 'LC_CTYPE' => nil, 'LANG' => nil)
      out, err, status = Open3.capture3(isolated, SCRIPT, '--title-file', title_file, '--previous-file', prev_file)
      assert_equal '', err
      [out, status]
    end
  end
end

class AntigravityChatNameFallbackTest < Minitest::Test
  include AntigravityChatNameTestSupport

  NON_LOOPBACK = %w[evil.example.com:80 localhost@evil.com:80 localhost:52620/path
                    localhost [::1] http://localhost:52620].freeze

  def test_fallbacks_on_non_loopback_addresses
    NON_LOOPBACK.each do |addr|
      env = { 'ANTIGRAVITY_LS_ADDRESS' => addr, 'ANTIGRAVITY_CSRF_TOKEN' => CSRF, 'ANTIGRAVITY_CONVERSATION_ID' => 'c' }
      status, parsed = run_cli_json(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'non_loopback_address' }, parsed)
    end
  end

  def test_fallbacks_on_missing_env_through_script
    out, err, status = Open3.capture3({ 'ANTIGRAVITY_LS_ADDRESS' => nil, 'ANTIGRAVITY_CSRF_TOKEN' => nil,
                                        'RUBYOPT' => '-rnonexistent_shaka_test_gem' }, SCRIPT, '--get')
    assert_equal 1, status.exitstatus
    assert_equal '', err
    assert_equal({ 'status' => 'fallback', 'reason' => 'missing_env' }, JSON.parse(out))
  end

  def test_fallbacks_on_auth_error_without_leaking_csrf
    with_server(csrf: 'different-token') do |_server, env|
      status, raw = run_cli(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'http_401' }, JSON.parse(raw))
      refute_includes raw, CSRF
    end
  end

  def test_fallbacks_on_malformed_http_response
    with_server(raw_response: "NOT HTTP\r\n\r\n") do |_server, env|
      status, parsed = run_cli_json(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'request_failed' }, parsed)
    end
  end

  def test_fallbacks_on_readback_mismatch
    with_server(readback_title: 'Server rewrote title') do |_server, env|
      status, parsed = run_with_title_file(env, 'SHAKA #1392 · Expected')

      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'readback_mismatch', 'title' => 'Server rewrote title' },
                   parsed)
    end
  end

  def test_rejects_double_newline_invalid_utf8_and_bad_arguments_with_zero_requests
    with_server do |server, env|
      assert_invalid_title(server, env, "SHAKA #1392 · Title\n\n")
      assert_invalid_title(server, env, "SHAKA #1392 · \xFF\xFE".b)
      assert_invalid_args(env, ['positional-title'])
      assert_invalid_args(env, [])
      assert_invalid_args(env, ['--title-file', '/nonexistent/path/title.txt'])
      assert_invalid_args(env, ['--title-file', Dir.tmpdir])
      assert_empty server.requests
    end
  end

  private

  def assert_invalid_title(server, env, content)
    status, parsed = run_with_title_file(env, content)
    assert_equal 1, status
    assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_title' }, parsed)
    assert_empty server.requests
  end

  def assert_invalid_args(env, argv)
    status, parsed = run_cli_json(argv, env:)
    assert_equal 1, status
    assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_arguments' }, parsed)
  end
end
