# frozen_string_literal: true

require_relative 'wip_metadata_test'
require_relative 'description_usage_archive_test'

class RehearsalDisclosureTest < Minitest::Test
  include WipMetadataFixture

  def test_rehearsal_withholds_even_a_stale_locator_on_first_write_and_retry
    github = DescriptionUsageArchiveTest::MemoryGitHub.new
    environment = codex_env.merge('SHAKA_WITHHOLD_CHAT_LINK' => '1')
    2.times do
      draft = render(WIP, environment:, previous: github.stored['body'])
      refute_includes draft, UUID
      github.description(body: draft)
      assert_withheld(github.stored.fetch('body'))
    end
    assert_empty github.comments
    assert_equal LOCATOR, WIP.fetch('thread')
  end

  def test_refresh_removes_a_previously_authorized_link
    github = DescriptionUsageArchiveTest::MemoryGitHub.new
    github.description(body: render(WIP, environment: codex_env))
    assert_includes github.stored['body'], LOCATOR
    environment = codex_env.merge('SHAKA_WITHHOLD_CHAT_LINK' => '1')
    github.description(body: render(WIP, environment:, previous: github.stored['body']))
    assert_withheld(github.stored.fetch('body'))
  end

  def test_stale_locator_with_an_existing_withholding_marker
    environment = codex_env.merge('SHAKA_WITHHOLD_CHAT_LINK' => '1')
    assert_withheld(render(WIP, environment:, disclosure: { 'thread' => 'withheld' }))
  end

  def test_malformed_inputs_fail_closed
    environment = codex_env.merge('SHAKA_WITHHOLD_CHAT_LINK' => '1')
    [WIP.except('thread'), LOCATOR, WIP.merge('thread' => nil)].each do |spec|
      error = assert_raises(Shaka::Error) { render(spec, environment:) }
      refute_includes error.message, UUID
    end
    assert_raises(Shaka::Error) { render(WIP, environment:, disclosure: 'invalid') }
  end

  def test_switch_does_not_mask_invalid_disclosure_or_share_links
    environment = codex_env.merge('SHAKA_WITHHOLD_CHAT_LINK' => '1')
    assert_raises(Shaka::Error) { render(WIP, environment:, disclosure: { 'thread' => 'publish' }) }
    assert_raises(Shaka::Error) { render(WIP.merge('thread' => 'https://chatgpt.com/share/hidden'), environment:) }
  end

  private

  def assert_withheld(body)
    refute_includes body, UUID
    assert_includes body, '| Chat link | UNKNOWN |'
    assert_includes body, marker('alias' => 'available', 'host' => 'available', 'tag' => 'available',
                                 'thread' => 'withheld')
  end
end
