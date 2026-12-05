# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'
require_relative 'repository_fixture'
require_relative 'reviewer_command_fixture'
require_relative 'local_review_comment_test'
require 'shaka/repository_config'

# Which reviewer entries may run through an engine, and what a repository must say for one.
class ReviewEngineSchemaTest < Minitest::Test
  include RepositoryConfigTestHelpers

  KIMI = { 'provider' => 'moonshot', 'model_family' => 'kimi', 'engine' => 'opencode',
           'model' => 'moonshotai/kimi-k3', 'effort' => 'high' }.freeze

  def test_loads_any_vendor_through_opencode
    with_repository('review' => review_policy('local_review_agents' => [KIMI])) do |root|
      entry = Shaka::RepositoryConfig.load(root:).review.fetch('local_review_agents').first

      assert_equal KIMI, entry
    end
  end

  def test_refuses_an_engine_without_a_model_or_with_a_variant_in_the_model
    assert_agent_error(KIMI.except('model'), 'review.local_review_agents[0].model is required with engine: opencode')
    assert_agent_error(KIMI.merge('model' => 'moonshotai/kimi-k3#high'), 'must not name a variant; set effort instead')
  end

  def test_refuses_an_unknown_engine
    assert_agent_error(KIMI.merge('engine' => 'router'), 'review.local_review_agents[0].engine must be opencode')
  end

  private

  def assert_agent_error(entry, message)
    with_repository('review' => review_policy('local_review_agents' => [entry])) do |root|
      error = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }

      assert_includes error.message, message
    end
  end
end

# `shaka reviewer` selects an engine entry when the engine's CLI is on this machine.
class ReviewEngineSelectionTest < Minitest::Test
  include ReviewerCommandFixture

  KIMI = ReviewEngineSchemaTest::KIMI

  def test_an_opencode_entry_is_selected_once_opencode_is_installed
    with_repository do |root|
      rewrite_reviewers(root, [KIMI])
      Dir.mktmpdir do |tools|
        assert_equal ['not set up on this machine'], reasons(selection(root, '/usr/bin:/bin'))
        File.write(File.join(tools, 'opencode'), "#!/bin/sh\nexit 1\n")
        File.chmod(0o700, File.join(tools, 'opencode'))
        result = selection(root, "#{tools}:/usr/bin:/bin")

        assert_equal [%w[moonshot/kimi], ['available']], [result.fetch('reviewers'), reasons(result)]
      end
    end
  end

  def test_setup_guidance_names_opencode_for_an_engine_entry
    with_repository do |root|
      rewrite_reviewers(root, [KIMI])
      notice = selection(root, '/usr/bin:/bin').fetch('setup_notices').first

      assert_equal 'moonshot/kimi', notice.fetch('reviewer')
      assert_includes notice.fetch('guidance'), 'Install opencode'
    end
  end

  private

  def reasons(result) = result.fetch('considered').map { |row| row.fetch('reason') }

  def selection(root, path)
    env = { 'SHAKA_RUBY' => RbConfig.ruby, 'PATH' => path, 'HOME' => isolated_home(root) }
    output, error, status = Open3.capture3(env, *COMMAND, 'reviewer', '--root', root, '--implementer', 'openai/codex')
    assert_predicate status, :success?, error
    JSON.parse(output)
  end
end

# The published round names the engine, and the vendor CLI's catalog does not judge OpenCode's model names.
class ReviewEngineCommentTest < Minitest::Test
  include LocalReviewCommentFixture

  def test_the_reviewer_cell_names_the_engine_without_a_catalog_notice
    body = render('rounds' => [round(engine: 'opencode', model: 'openai/gpt-6-sol', requested_model: 'openai/gpt-6-sol',
                                     effort: 'turbo')])

    assert_includes body, '| openai/codex<br>engine opencode<br>model openai/gpt-6-sol<br>effort UNKNOWN |'
    refute_includes body, '**Reviewer settings:**'
  end
end
