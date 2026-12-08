# frozen_string_literal: true

require_relative 'official_install_support'
require_relative 'install_repair_support'
require 'yaml'

class InstallCodexTowersTest < Minitest::Test
  include OfficialInstallSupport

  def setup
    super
    @mct_source = File.join(@root, 'skills/mct')
    FileUtils.cp_r(File.expand_path('../skills/mct', __dir__), @mct_source)
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def test_codex_discovery_and_update_retain_selected_companions
    installed, skills = install_codex_towers
    assert_discoverable_master(skills)
    update_source
    output, status = invoke('--directory', installed, '--update')
    assert_predicate status, :success?, output
    assert_equal 'rct version two', File.read(File.join(skills, 'rct/SKILL.md'))
    assert_includes File.read(File.join(skills, 'mct/SKILL.md')), 'Updated fixture.'
    assert_discoverable_master(skills)
    assert_predicate invoke('--directory', installed, '--verify').last, :success?
  end

  def test_adding_master_and_reinstalling_preserves_repository_tower
    official_install
    assert_predicate invoke('--with-rct').last, :success?
    output, status = invoke('--with-mct')
    assert_predicate status, :success?, output
    output, status = invoke
    assert_predicate status, :success?, output
    %w[shaka rct mct].each { |name| assert File.symlink?(File.join(@skills_dir, name)), name }
    assert_discoverable_master(@skills_dir)
  end

  def test_maintenance_cannot_change_master_selection
    official_install
    %w[--update --verify].each do |action|
      output, status = invoke(action, '--with-mct')
      refute_predicate status, :success?
      assert_includes output, 'Use bin/install to change installation selections'
    end
    refute_path_exists File.join(@skills_dir, 'mct')
  end

  def test_healthy_status_offers_an_advisory_check
    installed, = install_codex_towers
    installer = File.join(installed, 'bin/install')
    output, process = Open3.capture2e({ 'HOME' => @home }, RbConfig.ruby, installer, '--status')
    assert_predicate process, :success?, output
    assert_includes output, 'update-check'
    refute_includes output, 'install --update'
  end

  def test_pulled_checkout_routes_to_tower_recovery
    installed, = install_codex_towers
    update_source
    git('-C', installed, 'pull', '-q', '--ff-only')
    output, process = invoke('--directory', installed, '--status', '--json')
    assert_predicate process, :success?, output
    state = JSON.parse(output)
    assert_equal 'B1', state.fetch('state')
    assert_nil state['next_command']
    assert_includes state.fetch('decision'), '#repair-a-broken-installation'
    assert_recovery_refusal(installed)
  end

  private

  def assert_recovery_refusal(installed)
    output, process = invoke('--directory', installed, '--verify')
    refute_predicate process, :success?, output
    assert_includes output, '#repair-a-broken-installation'
    refute_includes output, 'install --update'
  end

  def install_codex_towers
    installed = File.join(@directory, 'installation')
    output, status = invoke('--directory', installed, '--repository', @remote,
                            '--agent', 'codex', '--with-rct', '--with-mct')
    assert_predicate status, :success?, output
    assert_includes output, 'Use update-check for scheduled Codex tower checks.'
    refute_includes output, 'install --update'
    skills = File.join(@home, '.agents/skills')
    assert_equal %w[mct rct shaka], Dir.children(skills).reject { |name| name.start_with?('.') }.sort
    [installed, skills]
  end

  def update_source
    File.write(File.join(@rct_source, 'SKILL.md'), 'rct version two')
    File.open(File.join(@mct_source, 'SKILL.md'), 'a') { |file| file.puts 'Updated fixture.' }
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def assert_discoverable_master(skills)
    path = File.join(skills, 'mct/SKILL.md')
    assert File.symlink?(File.join(skills, 'mct'))
    metadata = YAML.safe_load(File.read(path).split('---', 3)[1])
    assert_equal 'mct', metadata.fetch('name')
    refute_empty metadata.fetch('description')
  end
end

class InstallCodexTowerRecoveryTest < Minitest::Test
  include InstallScenarioSupport
  include InstallRepairSupport

  def setup
    super
    @installed = local_install('--with-rct')
  end

  def test_take_over_refuses_a_pending_source_before_moving_links
    target = clone_to(File.join(@directory, 'destination'))
    mark_pending
    before = snapshot
    output, process = take_over(target)
    refute_predicate process, :success?, output
    assert_includes output, 'source tower installation has a pending revision'
    assert_equal before, snapshot
    refute_path_exists install_record(target)
  end

  def test_same_sha_take_over_leaves_the_source_staging_intact
    target = clone_to(File.join(@directory, 'destination'))
    staging, marker = stage_update
    output, process = take_over(target)
    assert_predicate process, :success?, output
    assert_equal "#{staging}\n", File.read(marker)
    assert_path_exists staging
    assert_equal File.join(File.realpath(target), 'skills/shaka'), File.realpath(host_link)
    assert_equal git('-C', @installed, 'rev-parse', 'HEAD'), git('-C', target, 'rev-parse', 'HEAD')
  end

  def test_repair_leaves_a_tower_split_in_place
    run_install(@root, '--directory', @root, '--repository', @remote, '--agent', 'cursor')
    assert_recovery_decision('C5')
  end

  def test_repair_leaves_local_tower_commits_in_place
    commit(@installed, 'local tower change')
    assert_recovery_decision('B2')
  end

  def test_development_status_keeps_tower_links_in_place
    git('-C', @installed, 'branch', 'local-development')
    problem = status(@installed).fetch('findings').find { |finding| finding['id'] == 'C3' }
    assert_nil problem.fetch('next_command')
    assert_includes problem.fetch('decision'), '#repair-a-broken-installation'
  end

  def test_missing_ruby_alone_requires_a_recovery_decision
    File.write(File.join(@installed, '.git/shaka-ruby'), "/missing/ruby\n")
    assert_recovery_decision('B8')
  end

  def test_missing_tower_link_can_be_restored_at_the_recorded_sha
    link = File.join(@home, '.agents/skills/rct')
    before = File.read(install_record(@installed))
    File.unlink(link)
    run_next(status(@installed), 'B9')
    assert_equal before, File.read(install_record(@installed))
    assert_equal File.join(File.realpath(@installed), 'skills/rct'), File.realpath(link)
    run_install(@installed, '--verify')
  end

  private

  def assert_recovery_decision(state)
    assert_equal [state, nil], status(@installed).values_at('state', 'next_command')
    before = snapshot
    output, process = repair(@installed)
    refute_predicate process, :success?, output
    assert_includes output, '#repair-a-broken-installation'
    assert_equal before, snapshot
  end

  def install_record(checkout) = File.join(checkout, '.git/shaka-install.json')

  def mark_pending
    path = install_record(@installed)
    record = JSON.parse(File.read(path))
    File.write(path, JSON.generate(record.merge('pending_revision' => record.fetch('revision'))))
  end

  def stage_update
    staging = File.join(File.realpath(Dir.mktmpdir('shaka-update', @directory)), 'source')
    git('-C', @installed, 'worktree', 'add', '-q', '--detach', staging)
    marker = File.join(@installed, '.git/shaka-update-staging')
    File.write(marker, "#{staging}\n")
    [staging, marker]
  end

  def take_over(target)
    installer = File.join(@installed, 'bin/install')
    Open3.capture2e(environment, RbConfig.ruby, installer, '--take-over', '--directory', target)
  end
end

class InstallCodexTowerPendingRepairTest < Minitest::Test
  include InstallScenarioSupport

  def test_pending_update_stays_intact_when_ruby_is_missing
    installed = default_install('--with-rct')
    paths = interrupt_before_fast_forward(installed)
    before = installation_snapshot(installed, paths)
    report = status(installed)
    assert_equal ['B7', nil], report.values_at('state', 'next_command')
    assert_includes report.fetch('findings').map { |finding| finding['id'] }, 'B8'
    assert_recovery_required(installed, '--repair')
    assert_equal before, installation_snapshot(installed, paths)
  end

  def test_reinstall_and_missing_link_repair_preserve_pending_update
    installed = default_install('--with-rct')
    paths = interrupt_before_fast_forward(installed)
    before = installation_snapshot(installed, paths)
    assert_recovery_required(installed)
    assert_equal before, installation_snapshot(installed, paths)

    File.unlink(tower_link)
    assert_pending_blocks_repair(installed, 'B9')
    assert_equal before.merge(link: false), installation_snapshot(installed, paths)
  end

  def test_pending_update_blocks_split_and_orphan_repair
    installed = default_install('--with-rct')
    paths = interrupt_before_fast_forward(installed)
    paths.concat(install_cursor)
    before = installation_snapshot(installed, paths)
    assert_pending_blocks_repair(installed, 'C5')
    assert_equal before, installation_snapshot(installed, paths)

    File.unlink(tower_link)
    File.unlink(File.join(@home, '.agents/skills/shaka'))
    assert_pending_blocks_repair(installed, 'C1')
    assert_equal before.merge(link: false), installation_snapshot(installed, paths)
  end

  def test_staging_only_update_blocks_writes_even_when_ruby_and_a_link_are_missing
    installed = default_install('--with-rct')
    paths = abandoned_staging(installed)
    assert_staged_writes_refused(installed, paths)

    File.write(paths.first, "/missing/ruby\n")
    File.unlink(tower_link)
    assert_staged_writes_refused(installed, paths)
  end

  private

  def abandoned_staging(installed)
    marker = stage_update(installed, 'HEAD')
    data = File.join(File.read(marker).strip, 'ignored.fixture')
    File.open(File.join(installed, '.git/info/exclude'), 'a') { |file| file.puts 'ignored.fixture' }
    File.write(data, 'unrecorded staging data')
    [File.join(installed, '.git/shaka-ruby'), File.join(installed, '.git/shaka-install.json'), marker, data]
  end

  def assert_staged_writes_refused(installed, paths)
    before = installation_snapshot(installed, paths)
    assert_equal ['B7', nil], status(installed).values_at('state', 'next_command')
    assert_recovery_required(installed)
    %w[--update --repair].each { |flag| assert_recovery_required(installed, flag) }
    assert_equal before, installation_snapshot(installed, paths)
  end

  def install_cursor
    git('-C', @root, 'fetch', '-q', 'origin', 'main')
    run_install(@root, '--directory', @root, '--repository', @remote, '--agent', 'cursor')
    %w[shaka-install.json shaka-ruby].map { |name| File.join(@root, '.git', name) }
  end

  def assert_pending_blocks_repair(installed, other_state)
    before = snapshot
    report = status(installed)
    assert_equal ['B7', nil], report.values_at('state', 'next_command')
    assert_includes report.fetch('findings').map { |finding| finding['id'] }, other_state
    assert_recovery_required(installed, '--repair')
    assert_equal before, snapshot
  end

  def interrupt_before_fast_forward(installed)
    path = File.join(installed, '.git/shaka-install.json')
    ruby = File.join(installed, '.git/shaka-ruby')
    record = JSON.parse(File.binread(path))
    commit(@root, 'pending fixture update')
    git('-C', @root, 'push', '-q', @remote, 'HEAD:main')
    git('-C', installed, 'fetch', '-q', @remote, 'main')
    pending = git('-C', installed, 'rev-parse', 'FETCH_HEAD').strip
    File.write(path, JSON.generate(record.merge('pending_revision' => pending)))
    File.write(ruby, "/missing/ruby\n")
    [path, ruby, stage_update(installed, pending)]
  end

  def stage_update(installed, pending)
    staging = File.join(File.realpath(Dir.mktmpdir('shaka-update', @directory)), 'source')
    git('-C', installed, 'worktree', 'add', '--quiet', '--detach', staging, pending)
    record = File.join(installed, '.git/shaka-update-staging')
    File.write(record, "#{staging}\n")
    record
  end

  def installation_snapshot(installed, paths)
    { head: git('-C', installed, 'rev-parse', 'HEAD'),
      link: (File.symlink?(tower_link) ? File.readlink(tower_link) : File.exist?(tower_link)),
      worktrees: git('-C', installed, 'worktree', 'list', '--porcelain'),
      records: paths.map { |path| File.binread(path) } }
  end

  def tower_link = File.join(@home, '.agents/skills/rct')

  def assert_recovery_required(installed, *)
    output, process = Open3.capture2e(environment, RbConfig.ruby, File.join(installed, 'bin/install'), *)
    refute_predicate process, :success?, output
    assert_includes output, '#repair-a-broken-installation'
  end
end
