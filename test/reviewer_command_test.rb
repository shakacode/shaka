# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require_relative 'reviewer_command_fixture'

# The command the workflow invokes, and the trusted-ref path that keeps a candidate branch from
# nominating its own reviewer.
class ReviewerCommandTest < Minitest::Test
  include ReviewerCommandFixture

  def test_selects_a_reviewer_from_the_seam
    with_repository do |root|
      result = reviewer(root, '--implementer', 'claude')

      assert_equal 'different_provider', result.fetch('outcome')
      assert_equal 'codex', result.fetch('reviewer')
    end
  end

  def test_skips_an_unavailable_reviewer
    with_repository do |root|
      result = reviewer(root, '--implementer', 'claude',
                        '--unavailable', 'codex')

      assert_equal 'grok', result.fetch('reviewer')
    end
  end

  # A candidate that rewrites review.local_review_agents must not be able to nominate its own family.
  def test_reads_the_reviewer_list_from_the_trusted_ref
    with_repository do |root|
      commit_repository(root)
      rewrite_reviewers(root, [{ 'provider' => 'anthropic', 'model_family' => 'claude' }])

      candidate = reviewer(root, '--implementer', 'claude')
      trusted = reviewer(root, '--ref', 'HEAD', '--implementer', 'claude')

      assert_equal 'same_provider', candidate.fetch('outcome')
      assert_equal 'codex', trusted.fetch('reviewer')
    end
  end

  def test_validates_optional_command_migration_in_the_candidate_checkout
    with_repository do |root|
      write_command(root, 'validate-local')
      commit_repository(root)
      File.chmod(0o644, File.join(root, '.agents/shaka/bin/validate-local'))
      assert_reviewer_rejects(root, '.agents/shaka/bin/validate-local is not executable')
    end
  end

  def test_requires_at_least_one_implementer
    with_repository do |root|
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root)

      refute_predicate status, :success?
      assert_includes error, '--implementer is required'
    end
  end

  def test_rejects_a_value_that_names_no_supported_cli
    with_repository do |root|
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'anthropic')

      refute_predicate status, :success?
      assert_includes error, 'CLI[/MODEL]'
    end
  end

  # Earlier releases took PROVIDER/FAMILY; the refusal names the CLI spelling to use instead.
  def test_points_an_old_provider_value_at_its_cli
    with_repository do |root|
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'anthropic/claude')

      refute_predicate status, :success?
      assert_includes error, 'use claude or claude/MODEL instead of anthropic/claude'
    end
  end

  private

  def assert_reviewer_rejects(root, expected)
    _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                      '--ref', 'HEAD', '--implementer', 'claude')
    assert_includes error, expected, "expected reviewer failure, got status #{status.exitstatus}"
  end

  def commit_repository(root)
    git!(root, 'init')
    git!(root, 'add', '.')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', 'trusted')
  end

  def git!(root, *)
    output, status = Open3.capture2e('git', '-C', root, *)
    raise output unless status.success?
  end
end

class ReviewerLaunchSettingsTest < Minitest::Test
  include ReviewerCommandFixture

  def test_an_installed_grok_without_a_model_cannot_displace_a_runnable_reviewer
    with_repository do |root|
      result = reviewer(root, '--implementer', 'claude', '--count', '2')

      assert_equal %w[codex claude], result.fetch('reviewers')
      assert_includes result.fetch('considered').last.fetch('reason'), '--model is required'
    end
  end

  def test_task_model_keeps_the_bare_reviewer_identity_and_eligible_slot
    with_repository do |root|
      rewrite_reviewers(root, config['review']['local_review_agents'].reverse)
      args = ['--implementer', 'codex', '--count', '2']

      assert_equal %w[claude codex], reviewer(root, *args)['reviewers']
      result = reviewer(root, *args, '--task-model', 'grok/grok-4.7')
      assert_equal %w[grok claude], result['reviewers']
    end
  end

  def test_task_model_cannot_override_a_pinned_entry
    with_repository do |root|
      rewrite_reviewers(root, [{ 'cli' => 'grok', 'model' => 'grok-4.7' }])
      error = assert_raises(RuntimeError) { reviewer(root, '--implementer', 'codex', '--task-model', 'grok/grok-4') }
      assert_includes error.message, 'without a model'
    end
  end

  def test_effort_can_still_be_chosen_at_launch_when_startup_is_disabled
    with_repository do |root|
      path = File.join(root, '.agents/shaka/config.yml')
      settings = config
      settings['review']['local_review_agents'].first['effort'] = 'maximum'
      settings['review']['startup_check'] = false
      File.write(path, YAML.dump(settings))

      assert_equal %w[claude codex], reviewer(root, '--implementer', 'codex', '--count', '2')['reviewers']
    end
  end
end
