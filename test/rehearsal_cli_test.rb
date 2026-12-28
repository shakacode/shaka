# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'cli_opening_check_fakes'
require_relative 'wip_metadata_test'

class RehearsalCliTest < Minitest::Test
  include CliOpeningCheckFakes
  include WipMetadataFixture

  SUMMARY = 'Protect the rehearsal chat.'
  ROOT = File.expand_path('..', __dir__)
  CHOICE = JSON.parse(File.read(File.join(ROOT, 'eval/first-task-disclosure.json'))).freeze

  def test_first_write_and_retry_withhold_the_synthetic_locator
    Dir.mktmpdir do |dir|
      write_fake_commands(dir)
      2.times do |attempt|
        data = draft.merge('summary' => "Rehearsal attempt #{attempt}.")
        refute_includes JSON.generate(data), UUID
        body = publish(dir, data)
        assert_includes body, "Rehearsal attempt #{attempt}."
        assert_private(body)
      end
    end
  end

  def test_stale_locator_is_refused_unless_disclosure_changes
    Dir.mktmpdir do |dir|
      write_fake_commands(dir)
      _, error, status = invoke(dir, draft.merge('wip' => WIP))
      refute_predicate status, :success?
      refute_includes error, UUID
      refute_path_exists File.join(dir, 'published.md')
      assert_includes publish(dir, description_content.merge('wip' => WIP)), LOCATOR
    end
  end

  private

  def assert_private(body)
    refute_includes body, UUID
    assert_includes body, '| Chat link | UNKNOWN |'
    assert_includes body, marker('alias' => 'available', 'host' => 'available', 'tag' => 'available',
                                 'thread' => 'withheld')
  end

  def draft
    description_content.merge(CHOICE).merge('wip' => WIP.merge(CHOICE.fetch('wip')))
  end

  def fake_gh
    source = super.dup
    previous = "File.join(ENV.fetch('HOME'), 'published.md')"
    source.sub!("'body' => ''", "'body' => (File.exist?(#{previous}) ? File.read(#{previous}) : '')") ||
      raise('Missing fake pull body')
  end

  def environment(dir)
    cleared = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].to_h do |key|
      [key, nil]
    end
    SESSION_ENV_CLEARED.merge(cleared, codex_env, 'PATH' => FakeCommand.path(dir), 'HOME' => dir)
  end

  def publish(dir, data)
    _, error, status = invoke(dir, data)
    assert_predicate status, :success?, error
    File.read(File.join(dir, 'published.md'))
  end

  def invoke(dir, data)
    path = File.join(dir, 'content.json')
    File.write(path, JSON.generate(data))
    Open3.capture3(environment(dir), *SHAKA_COMMAND, 'description', 'owner/repo', '1', '--root', ROOT,
                   '--content-file', path)
  end
end
