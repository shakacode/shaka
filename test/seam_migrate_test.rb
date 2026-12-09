# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'yaml'
require 'shaka/seam'

module SeamMigrateHelpers
  COMMAND = SHAKA_COMMAND
  FIXTURES = File.expand_path('fixtures/seam_migrate', __dir__)

  private

  def migrate(root, sha, *flags)
    Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--from-ref', sha, *flags)
  end

  def migrate_report(root, sha, *flags)
    output, error, status = migrate(root, sha, *flags)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def with_predecessor_repository(fixture)
    Dir.mktmpdir('shaka-seam-migrate') do |root|
      install_wrappers(root)
      File.write(File.join(root, '.agents/shaka/config.yml'), File.read(File.join(FIXTURES, fixture)))
      sha = commit_repository(root)
      yield root, sha, snapshot(root)
    end
  end

  def install_wrappers(root)
    FileUtils.mkdir_p(File.join(root, '.agents/shaka/bin'))
    %w[setup validate test].each do |name|
      path = File.join(root, '.agents/shaka/bin', name)
      File.write(path, "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, path)
    end
  end

  def rewrite_yaml(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    File.write(path, YAML.dump(yield(data)))
    commit_repository(root)
  end

  def snapshot(root)
    paths = Dir.glob(File.join(root, '**/*'), File::FNM_DOTMATCH)
    paths.reject { |path| File.directory?(path) || path.include?('/.git/') }.to_h do |path|
      [path, [File.read(path), File.stat(path).mode & 0o777]]
    end
  end

  def commit_repository(root)
    git!(root, 'init') unless File.directory?(File.join(root, '.git'))
    git!(root, 'add', '.')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', 'trusted')
    sha, status = Open3.capture2('git', '-C', root, 'rev-parse', 'HEAD')
    raise 'rev-parse failed' unless status.success?

    sha.strip
  end

  def git!(root, *)
    output, status = Open3.capture2e('git', '-C', root, *)
    raise output unless status.success?
  end
end

class SeamMigrateHelpTest < Minitest::Test
  include SeamMigrateHelpers

  def test_help_lists_migrate
    output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--help')

    assert_predicate status, :success?, error
    assert_includes output, 'shaka seam migrate'
  end

  def test_plan_and_apply_cannot_be_combined
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      _output, error, status = migrate(root, sha, '--plan', '--apply')

      refute_predicate status, :success?
      assert_includes error, '--apply'
    end
  end
end

class SeamMigratePlanTest < Minitest::Test
  include SeamMigrateHelpers

  def test_plan_is_the_default_and_writes_nothing
    with_predecessor_repository('react_on_rails_shape.yml') do |root, sha, before|
      report = migrate_report(root, sha)
      validation = report.fetch('validation')

      assert_equal 'plan', report.fetch('mode')
      assert_equal before, snapshot(root)
      refute_empty validation.fetch('previous_trusted_ref')
      refute_empty validation.fetch('candidate_local')
      refute_equal validation.fetch('previous_trusted_ref'), validation.fetch('candidate_local')
    end
  end

  def test_react_on_rails_shape_classifies_fields_without_inferring_review_or_merge
    with_predecessor_repository('react_on_rails_shape.yml') do |root, sha|
      report = migrate_report(root, sha)

      assert_ror_classification(report)
      refute report.fetch('established').key?('review')
      refute report.fetch('established').key?('merge')
    end
  end

  def test_control_plane_flow_shape_retires_github_facts_and_keeps_typed_policy
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      report = migrate_report(root, sha)

      assert_cpf_classification(report)
      assert_equal 'none', report.dig('established', 'review', 'required')
      assert_equal 'ask', report.dig('established', 'merge', 'preference')
    end
  end

  def test_seam_required_checks_are_retained
    with_predecessor_repository('control_plane_flow_shape.yml') do |root|
      sha = rewrite_yaml(root) { |data| data.merge('merge' => data['merge'].merge('required_checks' => ['checks'])) }
      report = migrate_report(root, sha)

      assert_includes report.fetch('retained'), 'merge.required_checks'
      assert_equal ['checks'], report.dig('established', 'merge', 'required_checks')
    end
  end

  def test_plan_blocks_invalid_seam_required_checks
    with_predecessor_repository('control_plane_flow_shape.yml') do |root|
      sha = rewrite_yaml(root) { |data| data.merge('merge' => data['merge'].merge('required_checks' => [])) }

      assert_includes migrate_report(root, sha).fetch('blocking'), 'merge.required_checks must not be empty'
    end
  end

  def test_command_role_collision_chooses_the_stricter_temporary_behavior
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => swapped_commands) }
      collision = migrate_report(root, sha).fetch('command_collisions').find { |item| item.fetch('role') == 'test' }

      refute_nil collision
      assert_includes collision.fetch('temporary_behavior'), 'stricter'
      assert_includes collision.fetch('temporary_behavior'), '.agents/shaka/bin/validate'
    end
  end

  private

  def assert_ror_classification(report)
    assert_includes report.fetch('retained'), 'base_branch'
    assert_includes report.fetch('moved_to_agents'), 'review_gate'
    assert_includes report.fetch('moved_to_operational_config'), 'hosted_ci_trigger'
    assert_includes report.fetch('retired'), 'coordination_backend'
    assert_includes report.fetch('blocking'), 'review.required'
    assert_includes report.fetch('blocking'), 'merge.preference'
  end

  def assert_cpf_classification(report)
    assert_includes report.fetch('retained'), 'review.required'
    assert_includes report.fetch('retired'), 'commands'
    assert_includes report.fetch('retired'), 'protection'
    assert_includes report.fetch('retired'), 'merge.method'
    assert_includes report.fetch('moved_to_operational_config'), 'trusted_actions'
    assert_empty report.fetch('blocking')
  end

  def swapped_commands
    { 'setup' => '.agents/shaka/bin/setup', 'validate' => '.agents/shaka/bin/test',
      'test' => '.agents/shaka/bin/validate' }
  end
end

class SeamMigrateApplyTest < Minitest::Test
  include SeamMigrateHelpers

  def test_unknown_keys_block_rather_than_guess
    with_predecessor_repository('react_on_rails_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('mystery_policy' => 'do-not-guess') }

      assert_includes migrate_report(root, sha).fetch('blocking'), 'mystery_policy'
      _output, error, status = migrate(root, sha, '--apply', '--review-policy', 'none', '--merge-preference', 'ask')
      refute_predicate status, :success?
      assert_includes error, 'mystery_policy'
    end
  end

  def test_apply_refuses_when_review_or_merge_cannot_be_established
    with_predecessor_repository('react_on_rails_shape.yml') do |root, sha, before|
      _output, error, status = migrate(root, sha, '--apply')

      refute_predicate status, :success?
      assert_includes error, 'review.required'
      assert_equal before, snapshot(root)
    end
  end

  def test_apply_is_atomic_when_a_destination_already_exists
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      yaml = File.read(File.join(root, '.agents/shaka/config.yml'))
      File.symlink('elsewhere', File.join(root, '.agents/shaka.md'))
      _output, error, status = migrate(root, sha, '--apply')

      refute_predicate status, :success?
      assert_includes error, '.agents/shaka.md'
      assert_equal 'elsewhere', File.readlink(File.join(root, '.agents/shaka.md'))
      assert_equal yaml, File.read(File.join(root, '.agents/shaka/config.yml'))
    end
  end

  def test_apply_restores_original_contract_mode
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      yaml = File.join(root, '.agents/shaka/config.yml')
      File.chmod(0o600, yaml)
      File.chmod(0o644, File.join(root, '.agents/shaka/bin/validate'))
      migrate(root, sha, '--apply')

      assert_equal 0o600, File.stat(yaml).mode & 0o777
    end
  end

  def test_apply_writes_a_typed_seam_and_keeps_repository_wrappers
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      wrapper = File.read(File.join(root, '.agents/shaka/bin/validate'))
      report = migrate_report(root, sha, '--apply')
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))

      assert_typed_apply(root, report, config, wrapper)
    end
  end

  private

  def assert_typed_apply(root, report, config, wrapper)
    assert_equal 'apply', report.fetch('mode')
    assert_retired_keys_removed(config)
    assert_equal 'ask', config.dig('merge', 'preference')
    assert_pointer_and_wrappers(root, wrapper)
    resolved = File.realpath(root)
    assert_includes report.fetch('rollback'), "git -C #{resolved}"
    assert_includes report.fetch('rollback'), "rm -f #{File.join(resolved, '.agents/shaka.md')}"
  end

  def assert_retired_keys_removed(config)
    assert_equal 2, config.fetch('version')
    refute config.key?('commands')
    refute config.key?('protection')
    refute config.dig('merge', 'method')
  end

  def assert_pointer_and_wrappers(root, wrapper)
    assert_includes File.read(File.join(root, '.agents/shaka.md')), 'Generated by shaka seam migrate.'
    refute_includes File.read(File.join(root, '.agents/shaka.md')), 'Generated by `shaka seam init`'
    refute_includes File.read(File.join(root, '.agents/shaka.md')), '.agents/README.md'
    assert_equal wrapper, File.read(File.join(root, '.agents/shaka/bin/validate'))
  end
end

class SeamMigratePolicyOverlayTest < Minitest::Test
  include SeamMigrateHelpers

  def test_matching_policy_flags_keep_established_reviewers
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      report = migrate_report(root, sha, '--review-policy', 'none', '--merge-preference', 'ask')
      reviewers = report.dig('established', 'review', 'local_review_agents')

      assert_equal 'none', report.dig('established', 'review', 'required')
      assert_equal 'claude', reviewers.dig(0, 'cli')
      assert_equal 'codex', reviewers.dig(1, 'cli')
    end
  end

  def test_policy_flags_cannot_override_established_merge_preference
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      _output, error, status = migrate(root, sha, '--apply', '--merge-preference', 'auto')

      refute_predicate status, :success?
      assert_includes error, 'merge.preference'
    end
  end

  def test_non_hash_branches_block
    with_predecessor_repository('react_on_rails_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('branches' => '{login}-cursor/1-demo') }

      assert_includes migrate_report(root, sha).fetch('blocking'), 'branches'
    end
  end

  def test_unsupported_predecessor_version_blocks
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('version' => 2) }

      assert_includes migrate_report(root, sha).fetch('blocking'), 'version'
    end
  end

  def test_missing_review_check_blocks_before_apply
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('review' => { 'required' => 'always' })
      end

      assert_includes migrate_report(root, sha).fetch('blocking'), 'review.ci_review_jobs'
    end
  end

  def test_review_check_flag_clears_blocking
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => always_review_without_check(data)) }
      report = migrate_report(root, sha, *review_check_flags)

      refute_includes report.fetch('blocking'), 'review.ci_review_jobs'
      assert_equal ['example-review'], report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def test_review_check_flag_applies_the_named_check
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => always_review_without_check(data)) }
      applied = migrate_report(root, sha, '--apply', *review_check_flags)
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))

      assert_equal 'apply', applied.fetch('mode')
      assert_equal ['example-review'], config.dig('review', 'ci_review_jobs')
    end
  end

  def test_old_and_new_spellings_of_one_review_field_block
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => colliding_review(data)) }
      blocking = migrate_report(root, sha).fetch('blocking')

      assert_includes blocking, 'review.check (collides with review.ci_review_jobs)'
      assert_includes blocking, 'review.reviewers (collides with review.local_review_agents)'
    end
  end

  def test_setup_collision_names_the_setup_adapter
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => setup_collision_commands) }
      collision = migrate_report(root, sha).fetch('command_collisions').find { |item| item.fetch('role') == 'setup' }

      refute_nil collision
      assert_includes collision.fetch('temporary_behavior'), 'bin/bootstrap'
      refute_includes collision.fetch('temporary_behavior'), 'validate'
    end
  end

  def test_non_mapping_yaml_reports_blocking_without_a_stack_trace
    with_predecessor_repository('react_on_rails_shape.yml') do |root, _sha|
      File.write(File.join(root, '.agents/shaka/config.yml'), "---\n- not-a-mapping\n")
      sha = commit_repository(root)
      output, error, status = migrate(root, sha)

      assert_predicate status, :success?, error
      assert_includes JSON.parse(output).fetch('blocking'), '.agents/shaka/config.yml'
    end
  end

  def setup_collision_commands
    { 'setup' => 'bin/bootstrap', 'validate' => '.agents/shaka/bin/validate', 'test' => '.agents/shaka/bin/test' }
  end

  def colliding_review(data)
    reviewers = data.dig('review', 'reviewers').map(&:dup)
    { 'required' => 'always', 'ci_review_jobs' => ['claude-review'], 'check' => 'claude-review',
      'local_review_agents' => reviewers, 'reviewers' => reviewers.map(&:dup) }
  end

  def always_review_without_check(data)
    { 'required' => 'always', 'reviewers' => data.dig('review', 'reviewers') }
  end

  def review_check_flags
    ['--review-policy', 'always', '--ci-review-job', 'example-review']
  end
end

class SeamMigratePreviousCiJobKeyTest < Minitest::Test
  include SeamMigrateHelpers

  def test_previous_ci_agent_list_becomes_ci_jobs
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('review' => { 'required' => 'always', 'ci_review_agents' => ['claude-review'],
                                 'reviewers' => data.dig('review', 'reviewers') })
      end
      report = migrate_report(root, sha)

      assert_empty report.fetch('blocking')
      assert_equal ['claude-review'], report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def test_previous_ci_agent_scalar_names_the_required_list_shape
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('review' => { 'required' => 'always', 'ci_review_agents' => 'claude-review',
                                 'reviewers' => data.dig('review', 'reviewers') })
      end
      report = migrate_report(root, sha)

      assert_includes report.fetch('blocking'),
                      'review.ci_review_agents must be a list of CI job names before moving to review.ci_review_jobs'
    end
  end
end

class SeamMigrateCiJobListTest < Minitest::Test
  include SeamMigrateHelpers

  def test_a_string_under_the_current_ci_key_blocks
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => scalar_current_review(data)) }
      report = migrate_report(root, sha)

      assert_includes report.fetch('blocking'), 'review.ci_review_jobs'
      assert_nil report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def test_a_legacy_check_string_becomes_one_list_entry
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => legacy_check_review(data, 'check')) }
      report = migrate_report(root, sha)

      refute_includes report.fetch('blocking'), 'review.ci_review_jobs'
      assert_equal ['claude-review'], report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def test_a_string_ci_key_still_blocks_when_review_is_not_required
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => unrequired_scalar_review(data)) }
      blocking = migrate_report(root, sha).fetch('blocking')

      assert_includes blocking, 'review.ci_review_jobs must be a list of CI job names'
    end
  end

  def test_a_blank_ci_job_name_blocks_the_plan
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => blank_ci_review(data)) }
      blocking = migrate_report(root, sha).fetch('blocking')

      assert_includes blocking, 'review.ci_review_jobs[0] must be a non-empty string'
    end
  end

  def test_ci_review_jobs_block_when_review_is_not_required
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => unrequired_ci_review(data)) }
      blocking = migrate_report(root, sha).fetch('blocking')

      assert_includes blocking, 'review.ci_review_jobs must be omitted when review.required is none'
    end
  end

  def test_an_array_under_a_legacy_check_key_blocks
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => legacy_array_review(data)) }
      report = migrate_report(root, sha)

      assert_includes report.fetch('blocking'), 'review.check'
      assert_nil report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def test_a_legacy_key_listed_first_names_that_key_in_the_collision
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => legacy_first_collision(data)) }
      blocking = migrate_report(root, sha).fetch('blocking')

      assert_includes blocking, 'review.check (collides with review.ci_review_jobs)'
      refute_includes blocking, 'review.ci_review_jobs (collides with review.ci_review_jobs)'
    end
  end

  def test_a_legacy_github_action_check_string_becomes_one_list_entry
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => legacy_check_review(data, 'github_action_check')) }
      report = migrate_report(root, sha)

      refute_includes report.fetch('blocking'), 'review.ci_review_jobs'
      assert_equal ['claude-review'], report.dig('established', 'review', 'ci_review_jobs')
    end
  end

  def scalar_current_review(data)
    { 'required' => 'always', 'ci_review_jobs' => 'claude-review',
      'reviewers' => data.dig('review', 'reviewers') }
  end

  def blank_ci_review(data)
    { 'required' => 'always', 'ci_review_jobs' => [''], 'reviewers' => data.dig('review', 'reviewers') }
  end

  def unrequired_scalar_review(data)
    { 'required' => 'none', 'ci_review_jobs' => 'claude-review', 'reviewers' => data.dig('review', 'reviewers') }
  end

  def unrequired_ci_review(data)
    { 'required' => 'none', 'ci_review_jobs' => ['claude-review'],
      'reviewers' => data.dig('review', 'reviewers') }
  end

  def legacy_array_review(data)
    { 'required' => 'always', 'check' => ['claude-review'], 'reviewers' => data.dig('review', 'reviewers') }
  end

  def legacy_first_collision(data)
    reviewers = data.dig('review', 'reviewers').map(&:dup)
    { 'required' => 'always', 'check' => 'claude-review', 'ci_review_jobs' => ['claude-review'],
      'reviewers' => reviewers }
  end

  def legacy_check_review(data, key)
    { 'required' => 'always', key => 'claude-review', 'reviewers' => data.dig('review', 'reviewers') }
  end
end

class SeamMigrateOptionalCommandTest < Minitest::Test
  include SeamMigrateHelpers

  def test_optional_command_collision_names_the_hyphenated_entry
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => optional_collision_commands) }
      collisions = migrate_report(root, sha).fetch('command_collisions')
      collision = collisions.find { |item| item.fetch('role') == 'validate_local' }

      refute_nil collision
      assert_includes collision.fetch('temporary_behavior'), 'script/fast'
      assert_includes collision.fetch('temporary_behavior'), '.agents/shaka/bin/validate-local'
    end
  end

  def test_missing_optional_entry_point_blocks_apply
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => optional_collision_commands) }
      before = snapshot(root)
      report = migrate_report(root, sha)

      assert_includes report.fetch('blocking'), '.agents/shaka/bin/validate-local'
      _output, error, status = migrate(root, sha, '--apply')
      refute_predicate status, :success?
      assert_includes error, 'validate-local'
      assert_equal before, snapshot(root)
    end
  end

  def test_worktree_optional_entry_clears_blocking
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => optional_collision_commands) }
      install_optional_wrapper(root)
      report = migrate_report(root, sha)

      refute_includes report.fetch('blocking'), '.agents/shaka/bin/validate-local'
      assert_equal 'apply', migrate_report(root, sha, '--apply').fetch('mode')
    end
  end

  def test_from_ref_optional_entry_does_not_replace_the_worktree
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      install_optional_wrapper(root)
      sha = rewrite_yaml(root) { |data| data.merge('commands' => optional_collision_commands) }
      File.delete(File.join(root, '.agents/shaka/bin/validate-local'))

      assert_includes migrate_report(root, sha).fetch('blocking'), '.agents/shaka/bin/validate-local'
    end
  end

  def test_operational_command_paths_are_not_removable
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('commands' => operational_commands) }

      refute_includes migrate_report(root, sha).fetch('adapters_eligible_for_removal'), '.agents/shaka/bin/docs'
    end
  end

  def optional_collision_commands
    {
      'setup' => '.agents/shaka/bin/setup',
      'validate' => '.agents/shaka/bin/validate',
      'test' => '.agents/shaka/bin/test',
      'validate_local' => 'script/fast'
    }
  end

  def operational_commands
    optional_collision_commands.merge('docs' => '.agents/shaka/bin/docs')
  end

  def install_optional_wrapper(root)
    path = File.join(root, '.agents/shaka/bin/validate-local')
    File.write(path, "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, path)
  end
end

class SeamMigrateRecoveryLocationsTest < Minitest::Test
  include SeamMigrateHelpers

  def test_previous_privacy_choice_survives_the_rename
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('recovery' => { 'workspace_path' => false }) }
      report = migrate_report(root, sha)

      assert_empty report.fetch('blocking')
      assert_equal({ 'include_checkout_path' => false }, report.dig('established', 'wip'))
    end
  end

  def test_empty_previous_group_keeps_default_location_behavior
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('recovery' => {}) }
      report = migrate_report(root, sha)

      assert_empty report.fetch('blocking')
      assert_equal({}, report.dig('established', 'wip'))
    end
  end

  def test_intermediate_location_name_preserves_the_privacy_choice
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('recovery' => { 'publish_locations' => false }) }
      report = migrate_report(root, sha)

      assert_empty report.fetch('blocking')
      assert_equal({ 'include_checkout_path' => false }, report.dig('established', 'wip'))
    end
  end

  def test_two_old_location_names_block_instead_of_choosing_one
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('recovery' => { 'workspace_path' => false, 'publish_locations' => true })
      end

      refute_empty migrate_report(root, sha).fetch('blocking')
    end
  end

  def test_plan_moves_to_agent_instructions_instead_of_being_silently_discarded
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('plan' => 'requirements.md') }
      report = migrate_report(root, sha)

      assert_includes report.fetch('moved_to_agents'), 'plan'
      refute report.fetch('established').key?('plan')
    end
  end

  def test_applied_migration_keeps_locations_private
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, sha|
      migrate_report(root, sha, '--apply')
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))

      assert_equal({ 'include_checkout_path' => false }, config.fetch('wip'))
    end
  end

  def test_conflicting_location_keys_block_instead_of_selecting_a_value
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('recovery' => { 'workspace_path' => false }, 'wip' => { 'include_locations' => true })
      end

      assert_includes migrate_report(root, sha).fetch('blocking'),
                      'recovery (collides with wip)'
    end
  end
end

class SeamMigrateReviewWaitTest < Minitest::Test
  include SeamMigrateHelpers

  def test_migration_preserves_all_and_conservatively_maps_swift_to_one
    { 'swift' => 'one', 'thorough' => 'all' }.each do |pace, expected|
      with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
        sha = rewrite_yaml(root) { |data| data.merge('review' => data.fetch('review').merge('pace' => pace)) }
        migrate_report(root, sha, '--apply')
        config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))

        assert_equal expected, config.dig('review', 'ci_review_wait')
        refute config.fetch('review').key?('pace')
      end
    end
  end

  def test_conflicting_wait_keys_block_in_either_order
    [{ 'pace' => 'thorough', 'ci_review_wait' => 'none' },
     { 'ci_review_wait' => 'none', 'pace' => 'thorough' }].each do |settings|
      with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
        sha = rewrite_yaml(root) { |data| data.merge('review' => data.fetch('review').merge(settings)) }

        assert_includes migrate_report(root, sha).fetch('blocking'),
                        'review.pace (collides with review.ci_review_wait)'
      end
    end
  end

  def test_unknown_pace_blocks_instead_of_disabling_the_wait
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('review' => data.fetch('review').merge('pace' => 'fast')) }

      assert_includes migrate_report(root, sha).fetch('blocking'), 'review.pace must be swift or thorough'
    end
  end
end

class SeamMigrateCurrentLayoutTest < Minitest::Test
  include SeamMigrateHelpers

  CURRENT_SETTINGS = {
    'version' => 1, 'repo_prefix' => 'CUR',
    'review' => { 'required' => 'always', 'ci_review_jobs' => ['review'], 'startup_check' => false,
                  'local_max_rounds' => 3 },
    'merge' => { 'preference' => 'ask', 'limits' => { 'max_commits' => 9 }, 'hold_labels' => ['hold'] },
    'checkpoint' => { 'enabled' => false }, 'pr_description' => { 'show_shaka_credit' => false },
    'prose_limits' => { 'max_sentence_words' => 35 }
  }.freeze

  LEGACY_REVIEWER_SELECTORS = CURRENT_SETTINGS.merge(
    'checkpoint' => { 'enabled' => false, 'reviewer' => 'openai/codex' },
    'pr_description' => { 'show_shaka_credit' => false, 'opening_check' => { 'reviewer' => 'openai/codex' } }
  ).freeze

  def test_current_settings_carry_over_on_apply
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { LEGACY_REVIEWER_SELECTORS }
      assert_empty migrate_report(root, sha).fetch('blocking')

      _output, error, status = migrate(root, sha, '--apply')

      assert_predicate status, :success?, error
      assert_current_settings(File.join(root, '.agents/shaka/config.yml'))
    end
  end

  def assert_current_settings(path)
    config = YAML.safe_load_file(path)
    assert_equal 'codex', config.fetch('checkpoint').delete('reviewer')
    assert_equal({ 'reviewer' => 'codex' }, config.fetch('pr_description').delete('opening_check'))
    assert_equal CURRENT_SETTINGS.merge('version' => 2), config
  end

  def test_an_invalid_current_setting_blocks_in_the_plan
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { CURRENT_SETTINGS.merge('checkpoint' => { 'enabled' => 'yes' }) }

      assert(migrate_report(root, sha).fetch('blocking').any? { |entry| entry.include?('checkpoint.enabled') })
    end
  end

  def test_a_missing_prompt_file_blocks_in_the_plan
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      review = CURRENT_SETTINGS.fetch('review').merge('replacement_prompt_file' => '.agents/missing.md')
      sha = rewrite_yaml(root) { CURRENT_SETTINGS.merge('review' => review) }

      assert(migrate_report(root, sha).fetch('blocking').any? { |entry| entry.include?('.agents/missing.md') })
    end
  end

  def test_an_empty_optional_setting_is_dropped
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { CURRENT_SETTINGS.merge('repo_prefix' => nil) }

      assert_empty migrate_report(root, sha).fetch('blocking')
      assert_predicate migrate(root, sha, '--apply').last, :success?
      refute YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml')).key?('repo_prefix')
    end
  end

  def test_an_existing_pointer_stays_and_rollback_leaves_it_alone
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      pointer = File.join(root, '.agents/shaka.md')
      File.write(pointer, "our notes\n")
      sha = rewrite_yaml(root) { CURRENT_SETTINGS }
      refute_includes migrate_report(root, sha).fetch('rollback'), '.agents/shaka.md'

      assert_predicate migrate(root, sha, '--apply').last, :success?
      assert_equal "our notes\n", File.read(pointer)
    end
  end

  def test_settings_at_the_removed_path_block_the_migration
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      FileUtils.mv(File.join(root, '.agents/shaka/config.yml'), File.join(root, '.agents/agent-workflow.yml'))
      system('git', '-C', root, 'add', '-A', exception: true)
      system('git', '-C', root, '-c', 'user.name=T', '-c', 'user.email=t@example.com', 'commit', '-qm', 'old',
             exception: true)
      sha = Open3.capture2('git', '-C', root, 'rev-parse', 'HEAD').first.strip

      _output, error, status = migrate(root, sha)

      refute_predicate status, :success?
      assert_includes error, 'Cannot read .agents/shaka/config.yml'
    end
  end

  def test_the_earlier_wip_location_key_moves_to_the_checkout_path_setting
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) { |data| data.merge('wip' => { 'include_locations' => false }) }
      report = migrate_report(root, sha)

      assert_equal({ 'include_checkout_path' => false }, report.fetch('established').fetch('wip'))
      assert_includes report.fetch('retained'), 'wip.include_checkout_path'
    end
  end

  def test_the_earlier_wip_location_key_beside_the_current_one_blocks
    with_predecessor_repository('control_plane_flow_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data.merge('wip' => { 'include_locations' => false, 'include_checkout_path' => true })
      end

      assert_includes migrate_report(root, sha).fetch('blocking'),
                      'wip.include_locations must be the only boolean wip setting'
    end
  end
end

# Upgrading the worktree's own version 1 Shaka contract to version 2, without a predecessor ref.
class SeamVersionUpgradeTest < Minitest::Test
  include SeamMigrateHelpers

  def test_plan_shows_the_rewrite_and_writes_nothing
    with_version_one_contract do |root, before|
      output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root)

      assert_predicate status, :success?, error
      report = JSON.parse(output)
      assert_equal({ 'from' => 1, 'to' => 2 }, report.fetch('version'))
      reviewers = [{ 'from' => 'openai/codex', 'to' => { 'cli' => 'codex' } },
                   { 'from' => 'anthropic/claude', 'to' => { 'cli' => 'claude', 'model' => 'claude-sonnet-5-5' } }]
      assert_equal reviewers, report.fetch('reviewers')
      assert_equal before, snapshot(root)
    end
  end

  def test_apply_rewrites_entries_and_preserves_comments_and_existing_files
    with_version_one_contract do |root, _before|
      leftover = File.join(root, ".agents/shaka/config.yml.migrate-#{Process.pid}")
      File.binwrite(leftover, 'Previous migration contents')
      capture_io { assert_equal 0, Shaka::Seam.run(['migrate', '--root', root, '--apply']) }

      assert_equal 'Previous migration contents', File.binread(leftover)
      assert_version_two_contract(root)
    end
  end

  def test_apply_refuses_an_unsupported_pair_instead_of_guessing_a_cli
    agents = ['- provider: anthropic', '  model_family: sonnet']
    with_version_one_contract(first_entry: agents) do |root, _before|
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      refute_predicate status, :success?
      assert_includes error, 'which no supported CLI runs'
    end
  end

  def test_apply_refuses_entries_it_cannot_map_one_to_one
    agents = ['- provider: openai', '  model_family: codex', '  effort: 3']
    with_version_one_contract(first_entry: agents) do |root, _before|
      before = File.read(File.join(root, '.agents/shaka/config.yml'))
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      refute_predicate status, :success?
      assert_includes error, 'review.local_review_agents[0].effort must be a level name such as medium'
      assert_equal before, File.read(File.join(root, '.agents/shaka/config.yml'))
    end
  end

  def test_migration_requires_a_model_before_writing_the_contract
    [%w[xai grok], %w[deepseek openrouter]].each do |provider, family|
      agents = ["- provider: #{provider}", "  model_family: #{family}"]
      assert_missing_model_leaves_contract_unchanged(agents)
    end
  end

  def test_migrate_is_a_no_op_for_a_version_2_contract
    with_version_one_contract do |root, _before|
      _output, _error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')
      assert_predicate status, :success?
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root)

      refute_predicate status, :success?
      assert_includes error, 'nothing to migrate'
    end
  end

  private

  def assert_missing_model_leaves_contract_unchanged(agents)
    with_version_one_contract(first_entry: agents) do |root, before|
      [[], ['--apply']].each do |options|
        _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, *options)
        refute_predicate status, :success?
        assert_includes error, 'model is required'
        assert_equal before, snapshot(root)
      end
    end
  end

  def with_version_one_contract(first_entry: ['- provider: openai', '  model_family: codex'], extra: [])
    Dir.mktmpdir('shaka-seam-upgrade') do |root|
      install_wrappers(root)
      File.write(File.join(root, '.agents/shaka/config.yml'), version_one_contract(first_entry, extra))
      yield root, snapshot(root)
    end
  end

  def upgraded_agents
    [{ 'cli' => 'codex' }, { 'cli' => 'claude', 'model' => 'claude-sonnet-5-5' }]
  end

  def assert_version_two_contract(root)
    path = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(path)
    assert_equal 2, config.fetch('version')
    assert_equal upgraded_agents, config.dig('review', 'local_review_agents')
    text = File.read(path)
    assert_includes text, '# Keep this comment.'
    assert_includes text, 'version: 2 # Settings format.'
    assert_includes text, 'local_review_agents: # Reviewers for this repository.'
    assert_includes text, '# Ours: the Codex default.'
  end

  def version_one_contract(first_entry, extra = [])
    agents = first_entry.map { |line| "    #{line}" } + [
      '    - provider: anthropic',
      '      model_family: claude',
      '      # Ours: the Codex default.',
      '      model: claude-sonnet-5-5 # Default: the Claude CLI default model.'
    ]
    lines = ['# Keep this comment.', 'version: 1 # Settings format.', 'review:', '  required: meaningful_changes',
             '  ci_review_jobs: [claude-review]', '  local_review_agents: # Reviewers for this repository.'] + agents +
            ['merge:', '  preference: ask'] + extra
    "#{lines.join("\n")}\n"
  end
end

class SeamVersionUpgradeFieldsTest < Minitest::Test
  include SeamMigrateHelpers

  POLICY_FLAGS = [%w[--review-policy none], %w[--ci-review-job claude-review], %w[--merge-preference auto]].freeze

  def test_worktree_upgrade_refuses_predecessor_policy_flags_without_writing
    with_contract(nil) do |root|
      %w[--plan --apply].product(POLICY_FLAGS).each do |mode, flag|
        _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, mode, *flag)
        refute_predicate status, :success?
        assert_includes error, 'require --from-ref'
        assert_equal "#{contract_lines(nil, []).join("\n")}\n", File.read(File.join(root, '.agents/shaka/config.yml'))
      end
    end
  end

  def test_apply_maps_version_one_google_gemini_to_agy
    agents = ['- provider: google', '  model_family: gemini', '  model: gemini-4-neon', '  effort: medium']
    with_contract(agents) do |root|
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      assert_predicate status, :success?, error
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))
      assert_equal({ 'cli' => 'agy', 'model' => 'gemini-4-neon', 'effort' => 'medium' },
                   config.dig('review', 'local_review_agents', 0))
    end
  end

  def test_apply_rewrites_version_one_checkpoint_and_opening_check_reviewers
    agents = ['- provider: google # Keep {team reviewer} comment.',
              '  model_family: "gemini"# Keep {model rationale} comment.', '  model: gemini-4-neon']
    extra = ['checkpoint: # Keep {team} checkpoint comment.', '  reviewer: openai/codex # Keep checkpoint comment.',
             'pr_description:', '  opening_check:', '    "reviewer": "google/gemini"# Keep opening comment.']
    with_contract(agents, extra:) do |root|
      assert_preview_preserves_bytes(root)
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      assert_predicate status, :success?, error
      assert_upgraded_fields(root)
    end
  end

  def test_apply_upgrades_checkpoint_reviewer_without_local_review_agents
    extra = ['checkpoint:', '  reviewer: openai/codex']
    with_contract(nil, extra:) do |root|
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      assert_predicate status, :success?, error
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))
      assert_equal 2, config.fetch('version')
      assert_equal 'codex', config.dig('checkpoint', 'reviewer')
    end
  end

  def test_apply_refuses_an_unsupported_opening_check_reviewer_pair
    agents = ['- provider: openai', '  model_family: codex']
    extra = ['pr_description:', '  opening_check:', '    reviewer: anthropic/sonnet']
    with_contract(agents, extra:) do |root|
      before = File.read(File.join(root, '.agents/shaka/config.yml'))
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      refute_predicate status, :success?
      assert_includes error, 'which no supported CLI runs'
      assert_equal before, File.read(File.join(root, '.agents/shaka/config.yml'))
    end
  end

  def test_apply_refuses_flow_style_checkpoint_reviewer_without_writing
    extra = ['checkpoint: { reviewer: openai/codex }']
    with_contract(nil, extra:) do |root|
      path = File.join(root, '.agents/shaka/config.yml')
      before = File.read(path)
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')

      refute_predicate status, :success?
      assert_includes error, 'is not a block mapping'
      assert_equal before, File.read(path)
    end
  end

  private

  def with_contract(first_entry, extra: [])
    Dir.mktmpdir('shaka-seam-upgrade-fields') do |root|
      install_wrappers(root)
      lines = contract_lines(first_entry, extra)
      File.write(File.join(root, '.agents/shaka/config.yml'), "#{lines.join("\n")}\n")
      yield root
    end
  end

  def contract_lines(first_entry, extra)
    agents = first_entry ? ['  local_review_agents:'] + first_entry.map { |line| "    #{line}" } : []
    ['version: 1', 'review:', '  required: meaningful_changes', '  ci_review_jobs: [claude-review]',
     *agents, 'merge:', '  preference: ask', *extra]
  end

  def assert_preview_preserves_bytes(root)
    path = File.join(root, '.agents/shaka/config.yml')
    before = File.read(path)
    output, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root)

    assert_predicate status, :success?, error
    assert_equal before, File.read(path)
    assert_equal(%w[checkpoint.reviewer pr_description.opening_check.reviewer],
                 JSON.parse(output).fetch('reviewer_fields').map { it.fetch('field') })
  end

  def assert_upgraded_fields(root)
    path = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(path)
    assert_equal 'agy', config.dig('review', 'local_review_agents', 0, 'cli')
    assert_equal 'codex', config.dig('checkpoint', 'reviewer')
    assert_equal 'agy', config.dig('pr_description', 'opening_check', 'reviewer')
    text = File.read(path)
    comments = ['# Keep {team reviewer} comment.', '# Keep {model rationale} comment.',
                '# Keep {team} checkpoint comment.', '# Keep checkpoint comment.', '# Keep opening comment.']
    comments.each { |comment| assert_includes text, comment }
  end
end

class SeamVersionUpgradePromptPathTest < Minitest::Test
  include SeamMigrateHelpers

  def test_shared_plan_and_apply_refuse_a_missing_review_prompt
    Dir.mktmpdir('seam-upgrade-shared') do |root|
      install_wrappers(root)
      File.write(File.join(root, '.agents/shaka/config.yml'), version_one_with_prompt)
      commit_repository(root)
      assert_shared_migration_refuses_missing_prompt(root)
    end
  end

  def test_a_quoted_prompt_path_with_braces_is_preserved
    Dir.mktmpdir('seam-upgrade-prompt') do |root|
      install_wrappers(root)
      contract = File.join(root, '.agents/shaka/config.yml')
      text = version_one_with_prompt
      File.write(contract, text)
      assert_migration_preserves_prompt(root, contract, text)
    end
  end

  private

  def assert_shared_migration_refuses_missing_prompt(root)
    before = snapshot(root)
    %w[--plan --apply].each do |flag|
      _, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, flag)
      refute_predicate status, :success?
      assert_includes error, '.agents/shaka/{team}/review.md'
      assert_equal before, snapshot(root)
    end
  end

  def assert_migration_preserves_prompt(root, path, original)
    prompt = File.join(root, '.agents/shaka/{team}/review.md')
    FileUtils.mkdir_p(File.dirname(prompt))
    File.write(prompt, 'Inspect reviewer settings.')
    commit_repository(root)
    _, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--plan')
    assert_predicate status, :success?, error
    assert_equal original, File.read(path)
    _, error, status = Open3.capture3(*COMMAND, 'seam', 'migrate', '--root', root, '--apply')
    assert_predicate status, :success?, error
    assert_includes File.read(path), 'replacement_prompt_file: ".agents/shaka/{team}/review.md" # Keep this path'
  end

  def version_one_with_prompt
    <<~YAML
      version: 1
      review:
        required: none
        local_review_agents:
          - provider: openai
            model_family: codex
            replacement_prompt_file: ".agents/shaka/{team}/review.md" # Keep this path
      merge:
        preference: ask
    YAML
  end
end
