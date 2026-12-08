# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require 'shaka/repository_config'

# The seam's ordered reviewer preference list and its identity requirements.
class ReviewPolicyTest < Minitest::Test
  include RepositoryConfigTestHelpers

  def test_names_the_ci_review_jobs_and_the_local_review_agents
    policy = {
      'required' => 'meaningful_changes',
      'ci_review_jobs' => ['claude-review'],
      'local_review_agents' => reviewers
    }
    with_repository('review' => policy) do |root|
      review = Shaka::RepositoryConfig.load(root:).review

      assert_equal ['claude-review'], review.fetch('ci_review_jobs')
      assert_equal 'codex', review.fetch('local_review_agents').first.fetch('cli')
    end
  end

  def test_loads_the_reviewer_preference_list_in_order
    with_repository do |root|
      review = Shaka::RepositoryConfig.load(root:).review
      clis = review.fetch('local_review_agents').map { |entry| entry.fetch('cli') }

      assert_equal 'meaningful_changes', review.fetch('required')
      assert_equal %w[codex claude], clis
    end
  end

  def test_points_a_retired_flat_field_at_the_reviewer_list
    retired = { 'required' => 'meaningful_changes', 'check' => 'claude-review',
                'model_family' => 'claude', 'provider' => 'anthropic', 'draft' => false }
    with_repository('review' => retired) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.model_family moved into review.local_review_agents'
    end
  end

  def test_keeps_reviewer_preferences_when_no_native_gate_is_required
    with_repository('review' => { 'required' => 'none', 'local_review_agents' => reviewers }) do |root|
      review = Shaka::RepositoryConfig.load(root:).review
      clis = review.fetch('local_review_agents').map { |entry| entry.fetch('cli') }

      assert_equal %w[codex claude], clis
    end
  end

  def test_rejects_ci_review_jobs_when_review_is_not_required
    policy = { 'required' => 'none', 'ci_review_jobs' => ['claude-review'] }
    with_repository('review' => policy) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_jobs must be omitted when review.required is none'
    end
  end
end

class ReviewerEntryPolicyTest < Minitest::Test
  include RepositoryConfigTestHelpers

  def assert_entry_error(entries, *messages)
    with_repository('review' => review_policy('local_review_agents' => entries)) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message
      messages.each { |expected| assert_includes message, expected }
    end
  end

  def test_requires_each_reviewer_to_name_its_cli
    assert_entry_error([{ 'model' => 'claude-sonnet-5-5' }], 'missing review.local_review_agents[0] key: cli')
  end

  def test_rejects_an_empty_reviewer_preference_list
    with_repository('review' => review_policy('local_review_agents' => [])) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.local_review_agents must not be empty'
    end
  end

  def test_rejects_a_repeated_reviewer_identity
    twice = reviewers + [reviewers.first]
    with_repository('review' => review_policy('local_review_agents' => twice)) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.local_review_agents repeats codex'
    end
  end

  # The effort joins the identity: the same CLI and model at two efforts are two reviewers.
  def test_allows_same_cli_and_model_at_different_efforts
    efforts = [{ 'cli' => 'codex', 'model' => 'gpt-x' },
               { 'cli' => 'codex', 'model' => 'gpt-x', 'effort' => 'high' }]
    with_repository('review' => review_policy('local_review_agents' => efforts)) do |root|
      review = Shaka::RepositoryConfig.load(root:).review

      assert_equal 2, review.fetch('local_review_agents').size
    end
  end

  def test_allows_distinct_model_routes_on_the_same_cli
    entries = %w[Route route].map { |model| { 'cli' => 'codex', 'model' => model } }
    with_repository('review' => review_policy('local_review_agents' => entries)) do |root|
      assert_equal entries, Shaka::RepositoryConfig.load(root:).review.fetch('local_review_agents')
    end
  end

  def test_names_the_entry_behind_an_unknown_reviewer_key
    assert_entry_error([reviewers.first, { 'cli' => 'grok', 'draft' => false }],
                       'unknown review.local_review_agents[1] key: draft')
  end

  # Selection folds CLI names, so two spellings of one CLI must not both validate.
  def test_rejects_a_repeated_reviewer_identity_differing_only_by_casing
    cased = reviewers + [{ 'cli' => 'Codex' }]
    with_repository('review' => review_policy('local_review_agents' => cased)) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.local_review_agents repeats codex'
    end
  end

  def test_rejects_a_cli_padded_with_whitespace
    assert_entry_error([{ 'cli' => 'codex ' }], 'cli must not start or end with whitespace')
  end

  def test_rejects_a_cli_containing_a_slash
    assert_entry_error([{ 'cli' => 'openai/codex' }], "cli must not contain '/'")
  end

  def test_rejects_an_unknown_cli
    assert_entry_error([{ 'cli' => 'opencode' }], 'must be a supported CLI: claude, codex, grok, agy, openrouter')
  end

  def test_points_version_1_keys_at_the_cli_and_the_migration
    assert_entry_error([{ 'provider' => 'openai', 'model_family' => 'codex' }],
                       'review.local_review_agents[0].provider is a version 1 key',
                       'name the cli instead', 'seam migrate --apply')
  end

  def test_requires_a_model_for_grok
    assert_entry_error([{ 'cli' => 'grok' }], 'review.local_review_agents[0].model is required for the grok reviewer')
  end

  def test_requires_a_model_for_openrouter
    assert_entry_error([{ 'cli' => 'openrouter' }],
                       'review.local_review_agents[0].model is required for the openrouter reviewer')
  end

  def test_an_openrouter_preset_must_use_supported_model_and_effort
    preset = { 'cli' => 'openrouter', 'model' => 'another-model' }
    assert_entry_error([preset], 'openrouter requires --model deepseek/deepseek-v4.1-flash')
    allowed_model = preset.merge('model' => 'deepseek/deepseek-v4.1-flash', 'effort' => 'medium')
    assert_entry_error([allowed_model], 'openrouter effort must be low, high, max')
  end

  def test_accepts_a_hint_within_its_length_limit
    hinted = [{ 'cli' => 'claude', 'hint' => 'Complex or risky changes' }]
    with_repository('review' => review_policy('local_review_agents' => hinted)) do |root|
      review = Shaka::RepositoryConfig.load(root:).review

      assert_equal 'Complex or risky changes', review.fetch('local_review_agents').first.fetch('hint')
    end
  end

  def test_rejects_an_empty_or_overlong_hint
    [{ 'cli' => 'claude', 'hint' => '  ' }, { 'cli' => 'claude', 'hint' => 'x' * 201 }].each do |entry|
      with_repository('review' => review_policy('local_review_agents' => [entry])) do |root|
        message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

        assert_includes message, 'must be 1 to 200 characters of plain single-line text'
      end
    end
  end
end

class RetiredReviewKeyTest < Minitest::Test
  include RepositoryConfigTestHelpers

  def test_points_the_old_ci_agent_key_at_job_names
    with_repository('review' => { 'required' => 'meaningful_changes',
                                  'ci_review_agents' => ['claude-review'] }) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_agents moved to review.ci_review_jobs'
    end
  end

  def test_rejects_a_retired_check_key
    with_repository('review' => { 'required' => 'meaningful_changes', 'check' => 'claude-review' }) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.check moved to review.ci_review_jobs'
    end
  end

  def test_rejects_a_retired_local_reviewers_key
    with_repository('review' => { 'required' => 'meaningful_changes', 'local_reviewers' => reviewers }) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.local_reviewers moved to review.local_review_agents'
    end
  end

  def test_rejects_a_retired_reviewers_key
    with_repository('review' => { 'required' => 'meaningful_changes', 'reviewers' => reviewers }) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.reviewers moved to review.local_review_agents'
    end
  end
end

class CiReviewJobsTest < Minitest::Test
  include RepositoryConfigTestHelpers

  def test_rejects_a_ci_review_job_name_that_is_not_a_list
    with_repository('review' => review_policy('ci_review_jobs' => 'claude-review')) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_jobs must be a list of CI job names'
    end
  end

  def test_rejects_an_empty_ci_review_job_list
    with_repository('review' => review_policy('ci_review_jobs' => [])) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_jobs must not be empty'
    end
  end

  def test_rejects_a_blank_ci_review_job_name
    with_repository('review' => review_policy('ci_review_jobs' => [''])) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_jobs[0] must be a non-empty string'
    end
  end

  def test_rejects_a_repeated_ci_review_job_name_differing_only_by_casing
    names = %w[Claude-Review claude-review]
    with_repository('review' => review_policy('ci_review_jobs' => names)) do |root|
      message = assert_raises(Shaka::Error) { Shaka::RepositoryConfig.load(root:) }.message

      assert_includes message, 'review.ci_review_jobs repeats claude-review'
    end
  end
end
