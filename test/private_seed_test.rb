# frozen_string_literal: true

require_relative 'private_setup_test'

module PrivateSeedFixture
  include PrivateSetupFixture

  def assert_seeded(worktree, ref)
    assert_includes File.read(config_path(worktree)), '# kept for the next task'
    assert_equal "Review carefully.\n", File.read(File.join(worktree, '.agents/shaka/review-prompt.md'))
    assert File.executable?(File.join(worktree, '.agents/shaka/bin/test'))
    assert_equal 'complete', Shaka::Configuration.private_source(root: worktree, ref:).status
  end

  def interrupted_seed_setup(worktree, ref, id, after: nil)
    seed_setup(worktree, ref, id).tap do |setup|
      setup.define_singleton_method(:write_seeded_file) do |path, content|
        super(path, content)
        raise Errno::EIO, path if after.nil? || path.end_with?("/#{after}")
      end
    end
  end

  def with_outside_private_link(worktree)
    Dir.mktmpdir('shaka-outside') do |outside|
      FileUtils.mkdir_p(File.join(worktree, '.agents'))
      File.symlink(outside, File.join(worktree, '.agents/shaka'))
      yield outside
    end
  end

  def with_seed_source
    with_setup do |root, ref|
      setup_private(root, ref)
      note_private_config(root, 'kept for the next task')
      File.write(File.join(root, '.agents/shaka/review-prompt.md'), "Review carefully.\n")
      id = File.basename(recovery(root).inspect_checkout.fetch('recovery'))
      yield root, ref, id
    end
  end

  def with_linked_worktree(root)
    Dir.mktmpdir('shaka-seed') do |parent|
      worktree = File.join(File.realpath(parent), 'next-task')
      git(root, 'worktree', 'add', '--quiet', '-b', 'next-task', worktree)
      yield worktree
    ensure
      git(root, 'worktree', 'remove', '--force', worktree) if worktree && File.directory?(worktree)
    end
  end

  def seed_setup(worktree, ref, id) = Shaka::Seam::PrivateSetup.new(root: worktree, ref:, options: { from: id })
  def seed(worktree, ref, id) = seed_setup(worktree, ref, id).setup
end

class PrivateSeedTest < Minitest::Test
  include PrivateSeedFixture

  def test_new_worktree_starts_with_the_clone_copy_including_edits
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        result = seed(worktree, ref, id)
        assert_equal [id, 'complete'], result.values_at('seeded_from', 'status')
        refute_equal result.fetch('recovery'), recovery(root).storage
        assert_seeded(worktree, ref)
      end
    end
  end

  def test_interrupted_seed_resumes
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        assert_raises(Shaka::Error) { interrupted_seed_setup(worktree, ref, id).setup }
        assert_equal 'complete', seed(worktree, ref, id).fetch('status')
      end
    end
  end

  def test_seed_interrupted_after_a_custom_file_resumes
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        assert_raises(Shaka::Error) { interrupted_seed_setup(worktree, ref, id, after: 'review-prompt.md').setup }
        assert_path_exists File.join(worktree, '.agents/shaka/review-prompt.md')
        assert_equal 'complete', seed(worktree, ref, id).fetch('status')
      end
    end
  end

  def test_symlinked_destination_is_refused_without_writing_outside
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        with_outside_private_link(worktree) do |outside|
          assert_raises(Shaka::Error) { seed(worktree, ref, id) }
          assert_empty Dir.children(outside)
        end
      end
    end
  end

  def test_seed_refuses_a_copy_with_a_link_and_names_it
    with_seed_source do |root, ref, _id|
      File.symlink('test', File.join(root, '.agents/shaka/bin/extra'))
      id = File.basename(recovery(root).inspect_checkout.fetch('recovery'))
      with_linked_worktree(root) do |worktree|
        error = assert_raises(Shaka::Error) { seed(worktree, ref, id) }
        assert_includes error.message, 'bin/extra'
        refute_path_exists File.join(worktree, '.agents/shaka')
      end
    end
  end

  def test_seed_refuses_after_team_adoption
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        FileUtils.mkdir_p(File.join(worktree, '.agents/shaka'))
        File.write(config_path(worktree), "version: 1\n")
        git(worktree, 'add', '-f', '.agents/shaka/config.yml')
        git(worktree, 'commit', '--quiet', '-m', 'adopt team settings')
        error = assert_raises(Shaka::Error) { seed(worktree, ref, id) }
        assert_includes error.message, 'Tracked Shaka configuration'
      end
    end
  end

  def test_seed_refuses_a_differing_destination
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        FileUtils.mkdir_p(File.join(worktree, '.agents/shaka'))
        File.write(File.join(worktree, '.agents/shaka/review-prompt.md'), "Mine.\n")
        assert_raises(Shaka::Error) { seed(worktree, ref, id) }
        assert_equal "Mine.\n", File.read(File.join(worktree, '.agents/shaka/review-prompt.md'))
      end
    end
  end

  def test_seed_refuses_generation_options_and_unknown_copies
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        mixed = options.merge(from: id)
        error = assert_raises(Shaka::Error) { Shaka::Seam::PrivateSetup.new(root: worktree, ref:, options: mixed).setup }
        assert_includes error.message, '--from'
        assert_raises(Shaka::Error) { seed(worktree, ref, 'f' * 64) }
        refute_path_exists File.join(worktree, '.agents/shaka')
      end
    end
  end

  def test_cli_seeds_from_a_listed_copy
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        output, = capture_io { Shaka::Seam.run(['private', 'list', '--root', worktree]) }
        assert_includes JSON.parse(output).map { |copy| copy.fetch('id') }, id
        output, = capture_io do
          assert_equal 0, Shaka::Seam.run(['private', 'setup', '--root', worktree, '--ref', ref, '--from', id])
        end
        assert_equal 'complete', JSON.parse(output).fetch('status')
      end
    end
  end
end

module PrivateLegacySeedFixture
  include PrivateSeedFixture

  private

  def assert_legacy_seed_cli(worktree, ref, id)
    status = nil
    output, error = capture_io do
      status = Shaka::Seam.run(['private', 'setup', '--root', worktree, '--ref', ref, '--from', id])
    end
    assert_equal 0, status, error
    assert_equal 'complete', JSON.parse(output).fetch('status')
  end

  def assert_seed_destination_untouched(worktree, exclude)
    refute_path_exists File.dirname(config_path(worktree))
    assert_nil Shaka::Seam::PrivateRecovery.new(root: worktree, assign_identity: false).storage
    assert_equal "# existing\n", File.read(exclude)
  end

  def migrate_and_inspect(root, ref)
    assert_equal 'partial', inspect_status(root)
    capture_io do
      assert_equal 0, Shaka::Seam.run(['migrate', '--root', root, '--apply', '--ref', ref])
    end
    assert_equal 'private', inspect_status(root)
  end

  def inspect_status(root, *flags)
    output, = capture_io { assert_equal 0, Shaka::Seam.run(['private', 'inspect', '--root', root, *flags]) }
    JSON.parse(output).fetch('status')
  end

  def restore_into_worktree(root, id)
    Dir.mktmpdir('shaka-recovered-seed') do |directory|
      copy = File.join(directory, 'inspection')
      capture_io do
        assert_equal 0, Shaka::Seam.run(['private', 'restore', '--root', root, '--id', id, '--to', copy])
      end
      FileUtils.cp_r(copy, File.dirname(config_path(root)))
    end
  end

  def legacy_backup(root, version_line: 'version: 1', prompt: '.agents/shaka/./review-prompt.md')
    path = File.join(recovery(root).storage, 'current/config.yml')
    data = YAML.safe_load_file(path)
    data['version'] = 1
    data['review']['local_review_agents'] = [{ 'provider' => 'openai', 'model_family' => 'codex', 'effort' => 'high' }]
    data['review']['replacement_prompt_file'] = prompt
    text = "#{YAML.dump(data).sub('version: 1', version_line)}# kept for the next task\n# café\n".b
    File.binwrite(path, text)
    [path, text]
  end

  def assert_upgraded_copy(root, worktree, ref)
    assert_seeded(worktree, ref)
    assert_includes File.read(config_path(worktree), encoding: 'UTF-8'), '# café'
    data = YAML.safe_load_file(config_path(worktree))
    assert_equal 2, data['version']
    assert_equal [{ 'cli' => 'codex', 'effort' => 'high' }], data.dig('review', 'local_review_agents')
    relative = '.agents/shaka/bin/test'
    assert_equal File.binread(File.join(root, relative)), File.binread(File.join(worktree, relative))
  end
end

class PrivateLegacySeedTest < Minitest::Test
  include PrivateLegacySeedFixture

  def test_cli_seeds_a_version_1_copy_without_changing_it
    with_seed_source do |root, ref, id|
      backup, original = legacy_backup(root)
      with_linked_worktree(root) do |worktree|
        assert_legacy_seed_cli(worktree, ref, id)
        assert_upgraded_copy(root, worktree, ref)
        assert_equal original, File.binread(backup)
      end
    end
  end

  def test_unrewritable_copy_leaves_the_destination_and_git_exclude_untouched
    with_seed_source do |root, ref, id|
      backup, original = legacy_backup(root, version_line: 'version: 0x1')
      exclude = File.join(root, '.git/info/exclude')
      File.write(exclude, "# existing\n")
      with_linked_worktree(root) do |worktree|
        assert_raises(Shaka::Error) { seed(worktree, ref, id) }
        assert_seed_destination_untouched(worktree, exclude)
        assert_equal original, File.binread(backup)
      end
    end
  end

  def test_seed_resolves_prompt_casing_on_a_case_insensitive_checkout
    with_seed_source do |root, ref, id|
      with_linked_worktree(root) do |worktree|
        git_entry = File.join(worktree, '.git')
        skip 'case-sensitive filesystem' unless File.identical?(git_entry, File.join(worktree, '.GIT'))

        backup, original = legacy_backup(root, prompt: '.Agents/shaka/Review-Prompt.md')
        assert_legacy_seed_cli(worktree, ref, id)
        assert_upgraded_copy(root, worktree, ref)
        assert_equal original, File.binread(backup)
      end
    end
  end
end

class PrivateLegacyRestoreTest < Minitest::Test
  include PrivateLegacySeedFixture

  def test_migrating_and_inspecting_a_live_source_carries_forward_its_latest_prompt
    with_seed_source do |root, ref, id|
      File.binwrite(config_path(root), legacy_backup(root).last)
      relative = '.agents/shaka/review-prompt.md'
      File.write(File.join(root, relative), "Latest private instructions.\n")
      migrate_and_inspect(root, ref)
      with_linked_worktree(root) do |worktree|
        assert_legacy_seed_cli(worktree, ref, id)
        assert_equal "Latest private instructions.\n", File.read(File.join(worktree, relative))
      end
    end
  end

  def test_a_restored_version_1_copy_can_be_migrated_and_inspected
    with_seed_source do |root, ref, id|
      backup, original = legacy_backup(root)
      FileUtils.rm_r(File.dirname(config_path(root)))
      restore_into_worktree(root, id)

      migrate_and_inspect(root, ref)
      assert_upgraded_copy(root, root, ref)
      assert_equal original, File.binread(backup.sub('/current/', '/previous/'))
    end
  end

  def test_private_migration_reads_a_tracked_prompt_omitted_by_sparse_checkout
    with_seed_source do |root, _ref, id|
      configure_sparse_prompt_source(root, 'team-review.md')
      backup, original = legacy_backup(root, prompt: 'team-review.md')
      FileUtils.rm_r(File.dirname(config_path(root)))
      restore_into_worktree(root, id)
      migrate_and_inspect(root, head(root))

      assert_seeded(root, head(root))
      assert_equal original, File.binread(backup.sub('/current/', '/previous/'))
    end
  end

  def test_private_migration_keeps_the_version_1_contract_if_the_prompt_is_unavailable
    with_seed_source do |root, ref, _id|
      _, original = legacy_backup(root, prompt: 'missing-team-review.md')
      File.binwrite(config_path(root), original)
      capture_io do
        assert_equal 1, Shaka::Seam.run(['migrate', '--root', root, '--apply', '--ref', ref])
      end
      assert_equal original, File.binread(config_path(root))
    end
  end

  private

  def configure_sparse_prompt_source(root, relative)
    File.write(File.join(root, relative), "Trusted review instructions.\n")
    commit_file(root, relative, 'publish team review instructions')
    git(root, 'sparse-checkout', 'set', '--no-cone', '/*', "!/#{relative}")
    refute_path_exists File.join(root, relative)
  end
end

class PrivateRecoveryRefTest < Minitest::Test
  include PrivateLegacySeedFixture

  def test_private_migration_uses_the_pinned_default_when_the_task_lacks_its_prompt
    with_seed_source do |root, _ref, id|
      default = divergent_prompt(root, 'team-review.md', default_only: true)
      _, original = legacy_backup(root, prompt: 'team-review.md')
      File.binwrite(config_path(root), original)
      assert_private_migration_plan(root, default, expected: 0, unchanged: [config_path(root)])
      migrate_private(root, '--ref', default)
      assert_private_default_check(root, default)
      assert_equal 'private', inspect_status(root, '--ref', default)
      assert_equal id, File.basename(recovery(root).storage)
    end
  end

  def test_private_migration_refuses_a_prompt_only_present_on_the_task
    with_seed_source do |root, _ref, _id|
      default = divergent_prompt(root, 'team-review.md', default_only: false)
      backup, original = legacy_backup(root, prompt: 'team-review.md')
      File.binwrite(config_path(root), original)
      assert_private_migration_plan(root, default, expected: 1, unchanged: [config_path(root), backup])
      migrate_private(root, '--ref', default, expected: 1)
      assert_equal original, File.binread(config_path(root))
      assert_equal original, File.binread(backup)
      assert_equal 'partial', inspect_status(root, '--ref', default)
    end
  end

  def test_inspect_without_a_ref_does_not_refresh_from_a_stale_tracking_commit
    with_seed_source do |root, _ref, _id|
      prepare_stale_prompt(root)
      backup = File.join(recovery(root).storage, 'current/config.yml')
      original = File.binread(backup)
      assert_equal 'partial', inspect_status(root)
      assert_equal 'partial', inspect_status(root, '--ref', head(root))
      assert_equal original, File.binread(backup)
    end
  end

  private

  def assert_private_migration_plan(root, default, expected:, unchanged:)
    before = unchanged.map { |path| File.binread(path) }
    _, error = capture_io do
      assert_equal expected, Shaka::Seam.run(['migrate', '--root', root, '--plan', '--ref', default])
    end
    assert_includes error, 'team-review.md' if expected == 1
    assert_equal(before, unchanged.map { |path| File.binread(path) })
  end

  def prepare_stale_prompt(root)
    relative = 'team-review.md'
    File.write(File.join(root, relative), "An earlier team prompt.\n")
    commit_file(root, relative, 'add prompt')
    git(root, 'update-ref', 'refs/remotes/origin/main', head(root))
    git(root, 'rm', relative)
    git(root, 'commit', '-qm', 'remove the stale prompt')
    config = YAML.safe_load_file(config_path(root))
    config['review']['replacement_prompt_file'] = relative
    File.write(config_path(root), YAML.dump(config))
  end

  def divergent_prompt(root, relative, default_only:)
    base = head(root)
    git(root, 'branch', 'legacy-task')
    File.write(File.join(root, relative), "Repository review instructions.\n")
    commit_file(root, relative, 'add tracked prompt')
    default = default_only ? head(root) : base
    git(root, 'update-ref', 'refs/remotes/origin/main', default)
    git(root, 'checkout', '-q', 'legacy-task') if default_only
    default
  end

  def migrate_private(root, *flags, expected: 0)
    capture_io do
      assert_equal expected, Shaka::Seam.run(['migrate', '--root', root, '--apply', *flags])
    end
  end

  def assert_private_default_check(root, default)
    capture_io do
      assert_equal 0, Shaka::Seam.run(['private', 'check', '--root', root, '--ref', default])
    end
  end
end

class PrivateMigrationRecoveryTest < Minitest::Test
  include PrivateLegacySeedFixture

  def test_migration_preserves_live_edits_in_the_v1_rollback_copy
    with_seed_source do |root, ref, _id|
      backup, original = legacy_backup(root)
      live = "#{original}# edited after the last inspection\n".gsub("\n", "\r\n")
      File.binwrite(config_path(root), live)

      migrate_in_c_locale(root, ref)
      assert_includes File.binread(config_path(root)), "version: 2\r\n"
      assert_equal 'private', inspect_status(root, '--ref', ref)
      assert_equal live, File.binread(backup.sub('/current/', '/previous/'))
    end
  end

  def test_recovery_keeps_a_prompt_directory_named_like_migration_staging
    with_seed_source do |root, ref, id|
      relative = '.agents/shaka/.shaka-contract-migration-team/review.md'
      _, original = legacy_backup(root, prompt: relative)
      File.binwrite(config_path(root), original)
      write_private_prompt(root, relative)

      apply_private_migration(root, ref)
      assert_equal 'private', inspect_status(root, '--ref', ref)
      assert_seed_keeps_prompt(root, ref, id, relative)
    end
  end

  def test_private_migration_requires_the_verified_default_ref
    with_seed_source do |root, ref, _id|
      backup, original = legacy_backup(root)
      File.binwrite(config_path(root), original)
      assert_refusal_directs_to_the_default(root, ref)
      assert_migration_requires_ref(root)
      assert_equal original, File.binread(config_path(root))
      assert_equal original, File.binread(backup)
    end
  end

  def test_recovery_ignores_abandoned_migration_staging
    with_seed_source do |root, ref, id|
      _, original = legacy_backup(root)
      File.binwrite(config_path(root), original)
      staging = abandoned_staging(root)
      apply_private_migration(root, ref)
      assert_equal 'private', inspect_status(root, '--ref', ref)
      assert_seed_excludes_staging(root, ref, id, staging)
      assert_staging_does_not_rotate_recovery(root, ref, staging, original)
    end
  end

  private

  def migrate_in_c_locale(root, ref)
    %w[--plan --apply].each do |flag|
      _, error, status = Open3.capture3({ 'LC_ALL' => 'C' }, *SHAKA_COMMAND,
                                        'seam', 'migrate', '--root', root, '--ref', ref, flag)
      assert_predicate status, :success?, error
    end
  end

  def apply_private_migration(root, ref)
    capture_io { assert_equal 0, Shaka::Seam.run(['migrate', '--root', root, '--ref', ref, '--apply']) }
  end

  def write_private_prompt(root, relative)
    prompt = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(prompt))
    File.binwrite(prompt, "Review carefully.\n")
  end

  def assert_seed_keeps_prompt(root, ref, id, relative)
    with_linked_worktree(root) do |worktree|
      assert_equal 'complete', seed(worktree, ref, id).fetch('status')
      assert_equal "Review carefully.\n", File.binread(File.join(worktree, relative))
    end
  end

  def assert_refusal_directs_to_the_default(root, ref)
    _, error = capture_io do
      assert_equal 1, Shaka::Seam.run(['private', 'check', '--root', root, '--ref', ref])
    end
    assert_includes error, '--ref SHA'
  end

  def assert_migration_requires_ref(root)
    _, error = capture_io { assert_equal 1, Shaka::Seam.run(['migrate', '--root', root, '--apply']) }
    assert_includes error, '--ref SHA'
  end

  def abandoned_staging(root)
    staging = File.join(recovery(root).common_git_dir, '.shaka-contract-migration-fixture')
    FileUtils.mkdir_p(staging)
    File.binwrite(File.join(staging, 'config.yml'), 'abandoned proposed settings')
    staging
  end

  def assert_seed_excludes_staging(root, ref, id, staging)
    with_linked_worktree(root) do |worktree|
      assert_equal 'complete', seed(worktree, ref, id).fetch('status')
      refute_path_exists File.join(File.dirname(config_path(worktree)), File.basename(staging))
    end
  end

  def assert_staging_does_not_rotate_recovery(root, ref, staging, original)
    storage = recovery(root).storage
    previous = File.join(storage, 'previous', 'config.yml')
    assert_equal original, File.binread(previous)
    refute_path_exists File.join(storage, 'current', File.basename(staging))
    FileUtils.remove_entry(staging)
    assert_equal 'private', inspect_status(root, '--ref', ref)
    assert_equal original, File.binread(previous)
  end
end
