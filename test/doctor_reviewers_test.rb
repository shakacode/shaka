# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require_relative 'repository_fixture'

class DoctorReviewersTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers

  def test_lists_each_configured_cli_and_warns_when_the_requested_count_cannot_run
    report, blocked = with_reviewers(count: 2, available: %w[codex])

    assert_includes report, 'codex: codex on PATH'
    assert_includes report, 'claude: claude missing from PATH'
    assert_includes report, '1 reviewer preset available; 2 reviewers requested'
    assert_includes report, 'docs/settings.md#add-a-second-reviewer'
    refute blocked
  end

  def test_only_the_implementing_provider_degrades_without_blocking
    report, blocked = with_reviewers(count: 1, available: %w[codex])

    assert_includes report, "Only the current host's provider (openai) is available"
    refute blocked
  end

  def test_two_available_providers_are_healthy
    report, blocked = with_reviewers(count: 2, available: %w[codex claude])

    assert_includes report, '[HEALTHY] Reviewer CLIs'
    refute blocked
  end

  def test_two_distinct_presets_for_one_installed_cli_satisfy_the_count
    presets = [{ 'cli' => 'codex', 'effort' => 'low' }, { 'cli' => 'codex', 'effort' => 'medium' }]
    review = review_policy('local_review_count' => 2, 'local_review_agents' => presets)
    with_repository('review' => review) do |root|
      report, blocked = doctor(root:, executable: ->(name, *) { name == 'codex' })

      assert_includes report, '[HEALTHY] Reviewer CLIs'
      refute_includes report, 'reviewers requested'
      refute blocked
    end
  end

  def test_a_missing_configured_api_key_warns_even_when_other_reviewers_meet_the_count
    review = review_policy('local_review_count' => 2, 'local_review_agents' => agents + [deepseek_agent])
    with_repository('review' => review) do |root|
      report, blocked = doctor(root:, executable: ->(*) { true })

      assert_includes report, '[DEGRADED] Reviewer CLIs'
      assert_includes report, 'This repository configures openrouter/deepseek/deepseek-v4.1-flash#low reviews'
      assert_includes report, 'Set OPENROUTER_API_KEY'
      refute_includes report, 'Add a second reviewer'
      refute blocked
    end
  end

  def test_path_lookup_does_not_execute_the_reviewer
    Dir.mktmpdir('shaka-doctor-cli') do |path|
      command = File.join(path, 'codex')
      File.write(command, "#!/bin/sh\ntouch #{path}/ran\n")
      File.chmod(0o700, command)
      resolver = Shaka::Doctor::System.default.executable

      assert resolver.call('codex', path, File.expand_path('..', __dir__))
      refute resolver.call('claude', path, File.expand_path('..', __dir__))
      refute_path_exists File.join(path, 'ran')
    end
  end

  def test_an_identity_without_a_cli_adapter_is_reported
    review = { 'local_review_agents' => [{ 'cli' => 'custom' }] }
    inventory = Shaka::Doctor::CliInventory.new(root: Dir.pwd, environment: { 'PATH' => '', 'HOME' => '' })
    unsupported = inventory.call(review).find { |entry| entry.fetch(:identity) == 'custom' }

    assert_equal 'custom: no supported CLI adapter.', unsupported.fetch(:summary)
  end

  def test_no_configured_reviewers_keeps_fresh_host_review_healthy
    review = review_policy
    review.delete('local_review_agents')
    with_repository('review' => review) do |root|
      report, blocked = doctor(root:)
      assert_includes report, '[HEALTHY] Reviewer CLIs'
      assert_includes report, 'fresh host review remains available'
      refute blocked
    end
  end

  def test_optional_installed_providers_do_not_satisfy_configured_review_count
    review = review_policy('local_review_count' => 2, 'local_review_agents' => agents)
    with_repository('review' => review) do |root|
      report, blocked = doctor(root:, executable: ->(name, *) { name == 'grok' })

      assert_includes report, '0 reviewer presets available; 2 reviewers requested'
      assert_includes report, 'grok on PATH (optional)'
      refute blocked
    end
  end

  private

  def with_reviewers(count:, available:)
    review = review_policy('local_review_count' => count, 'local_review_agents' => agents)
    result = nil
    with_repository('review' => review) do |root|
      result = doctor(root:, host: 'codex', executable: ->(name, _path, _root) { available.include?(name) })
    end
    result
  end

  def agents
    [{ 'cli' => 'codex' },
     { 'cli' => 'claude' }]
  end

  def deepseek_agent
    { 'cli' => 'openrouter',
      'model' => 'deepseek/deepseek-v4.1-flash', 'effort' => 'low' }
  end
end

class AntigravityDoctorReviewersTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers

  def test_antigravity_accepts_a_non_google_reviewer_as_healthy
    review = review_policy('local_review_count' => 1,
                           'local_review_agents' => [{ 'cli' => 'codex' }])
    with_repository('review' => review) do |root|
      report, blocked = doctor(root:, host: 'antigravity', executable: ->(name, *) { name == 'codex' })
      assert_includes report, '[HEALTHY] Reviewer CLIs'
      refute blocked
    end
  end

  def test_antigravity_warns_when_only_a_google_reviewer_is_installed
    review = review_policy('local_review_count' => 1)
    check = Shaka::Doctor::ReviewerClis.new(root: '.', host: 'antigravity', environment: {},
                                            system: Shaka::Doctor::System.default)
    warnings = check.send(:warnings, [{ installed: true, provider: 'google', effective_identity: 'agy' }], review)
    assert_equal ["Only the current host's provider (google) is available; no different-provider CLI was found."],
                 warnings
  end
end
