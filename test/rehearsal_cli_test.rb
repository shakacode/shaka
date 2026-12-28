# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'cli_opening_check_fakes'
require_relative 'wip_metadata_test'

class RehearsalCliTest < Minitest::Test
  include CliOpeningCheckFakes
  include WipMetadataFixture

  SUMMARY = 'Protect the rehearsal chat.'
  ROOT = File.expand_path('..', __dir__)

  def test_standalone_description_first_write_and_retry
    Dir.mktmpdir do |dir|
      write_fake_commands(dir)
      2.times do
        body = publish(dir, environment(dir))
        refute_includes body, UUID
        assert_includes body, 'thread withheld'
      end
      assert_includes publish(dir, environment(dir).merge('SHAKA_WITHHOLD_CHAT_LINK' => nil)), LOCATOR
    end
  end

  def test_t3_refuses_a_stale_standalone_draft_before_writing
    Dir.mktmpdir do |dir|
      write_fake_commands(dir)
      env = environment(dir).merge('T3CODE_THREAD_ID' => UUID)
      _, error, status = invoke(dir, env)
      refute_predicate status, :success?
      assert_includes error, 'T3 Code'
      refute_path_exists File.join(dir, 'published.md')
    end
  end

  private

  def environment(dir)
    cleared = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].to_h do |key|
      [key, nil]
    end
    SESSION_ENV_CLEARED.merge(cleared, codex_env, 'PATH' => FakeCommand.path(dir), 'HOME' => dir,
                                                  'SHAKA_WITHHOLD_CHAT_LINK' => '1')
  end

  def publish(dir, env)
    _, error, status = invoke(dir, env)
    assert_predicate status, :success?, error
    File.read(File.join(dir, 'published.md'))
  end

  def invoke(dir, env)
    path = File.join(dir, 'content.json')
    File.write(path, JSON.generate(description_content.merge('wip' => WIP)))
    Open3.capture3(env, *SHAKA_COMMAND, 'description', 'owner/repo', '1', '--root', ROOT, '--content-file', path)
  end
end
