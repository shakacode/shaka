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

      assert_equal 'grok/grok-test', result.fetch('reviewer')
    end
  end

  def test_unknown_provider_can_still_review_in_a_fresh_context
    with_repository do |root|
      rewrite_reviewers(root, [{ 'cli' => 'codex' }], coverage: ['cursor'])
      result = reviewer(root, '--implementer', 'cursor/auto', '--implementer', 'codex', '--unavailable', 'codex')

      assert_equal ['same_model', 'cursor/auto'], result.values_at('outcome', 'reviewer')
      missing = result.dig('provider_coverage', 'gaps').map { |gap| gap['provider'] }
      assert_equal ['cursor'], missing
    end
  end

  def test_an_exact_failed_invocation_reaches_the_fresh_host_fallback
    with_repository do |root|
      path = File.join(root, '.agents/shaka/config.yml')
      settings = YAML.safe_load_file(path)
      settings.fetch('review').delete('local_review_agents')
      File.write(path, YAML.dump(settings))
      codex = 'codex/gpt-6-sol#medium'
      result = reviewer(root, '--implementer', 'cursor/auto', '--implementer', codex, '--unavailable-invocation', codex)

      assert_equal ['same_model', 'cursor/auto'], result.values_at('outcome', 'reviewer')
    end
  end

  # A candidate that rewrites review.local_review_agents must not be able to nominate its own family.
  def test_reads_the_reviewer_list_from_the_trusted_ref
    with_repository do |root|
      commit_repository(root)
      rewrite_reviewers(root, [{ 'cli' => 'claude' }])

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

  def test_rejects_a_malformed_implementer_identity
    with_repository do |root|
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'codex/')

      refute_predicate status, :success?
      assert_includes error, 'CLI[/MODEL][#EFFORT]'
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

class ReviewerPresetFallbackCommandTest < Minitest::Test
  include ReviewerCommandFixture

  PRESET = { 'cli' => 'codex', 'model' => 'gpt-6-sol', 'effort' => 'medium' }.freeze

  def test_an_exact_failure_does_not_cancel_an_unrelated_contributor_exclusion
    with_repository do |root|
      rewrite_reviewers(root, [{ 'cli' => 'codex', 'model' => 'Route-A', 'effort' => 'low' },
                               { 'cli' => 'codex', 'model' => 'Route-B', 'effort' => 'high' }])
      result = reviewer(root, '--implementer', 'codex/Route-A#low', '--implementer', 'claude',
                        '--unavailable', 'codex/Route-A#low', '--unavailable-invocation', 'codex/Route-B#high')

      assert_equal %w[same_model claude], result.values_at('outcome', 'reviewer')
      reasons = result.fetch('considered').map { |entry| entry.fetch('reason') }
      assert_equal %w[unavailable unavailable], reasons
    end
  end

  def test_a_failed_machine_filled_invocation_does_not_exclude_a_bare_contributor
    with_repository do |root|
      rewrite_reviewers(root, [{ 'cli' => 'codex' }])
      directory = File.join(isolated_home(root), '.agents/shaka')
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'local-reviewers.yml'), YAML.dump('version' => 1, 'reviewers' => [PRESET]))
      result = reviewer(root, '--implementer', 'codex', '--implementer', 'cursor/auto',
                        '--unavailable-invocation', 'codex/gpt-6-sol#medium')

      assert_equal %w[same_model codex], result.values_at('outcome', 'reviewer')
      assert_equal 'unavailable', result.fetch('considered').first.fetch('reason')
    end
  end
end
