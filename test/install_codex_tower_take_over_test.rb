# frozen_string_literal: true

require_relative 'install_repair_support'
require 'timeout'

module InstallTakeOverApprovalFixture
  include InstallScenarioSupport
  include InstallRepairSupport

  def setup
    super
    @installed = local_install('--with-rct')
    @destination = clone_to(File.join(@directory, 'destination'))
    @record = File.join(@installed, '.git/shaka-install.json')
    @tower_link = File.join(@home, '.agents/skills/rct')
    @approved = revision(@destination)
  end

  private

  def take_over_args(sha)
    file = File.join(@directory, 'approval.json')
    links = [host_link, @tower_link].to_h { |path| [path, (File.readlink(path) if File.symlink?(path))] }
    approval = { source: File.realpath(@installed), source_revision: revision(@installed),
                 destination: File.realpath(@destination), revision: sha, links: }
    File.write(file, JSON.generate(approval))
    ['--take-over', '--directory', @destination, '--approval-file', file]
  end

  def revision(checkout) = git('-C', checkout, 'rev-parse', 'HEAD').strip

  def add_source_host_link
    directory = FileUtils.mkdir_p(File.join(@home, '.cursor/skills')).first
    target = { 'directory' => directory, 'names' => ['shaka'] }
    link = File.join(directory, 'shaka')
    File.symlink(File.realpath(File.join(@installed, 'skills/shaka')), link)
    record = JSON.parse(File.binread(@record))
    File.write(@record, JSON.generate(record.merge('targets' => record.fetch('targets') + [target])))
    link
  end

  def assert_healthy_destination(pending)
    assert_equal pending, revision(@destination)
    assert_equal File.join(File.realpath(@destination), 'skills/shaka'), File.realpath(host_link)
    assert_equal File.join(File.realpath(@destination), 'skills/rct'), File.realpath(@tower_link)
    run_install(@destination, '--verify')
    assert_equal 'ok', status(@destination).fetch('severity')
  end

  def assert_retired_source(prior_record, staging)
    refute_path_exists @record
    retired = Dir.glob(File.join(File.dirname(@record), 'shaka-install.retired-*.json'))
    assert_equal 1, retired.size
    assert_equal prior_record, File.binread(retired.first)
    assert_equal "#{staging}\n", File.read(File.join(@installed, '.git/shaka-update-staging'))
    assert_path_exists staging
  end

  def assert_unmoved
    assert_equal File.join(File.realpath(@installed), 'skills/shaka'), File.realpath(host_link)
    assert_equal File.join(File.realpath(@installed), 'skills/rct'), File.realpath(@tower_link)
    refute_path_exists File.join(@destination, '.git/shaka-install.json')
    refute_path_exists File.join(@destination, '.git/shaka-ruby')
  end

  def preserve_staging(pending)
    stage = File.join(File.realpath(Dir.mktmpdir('shaka-update', @directory)), 'source')
    git('-C', @installed, 'worktree', 'add', '-q', '--detach', stage, pending)
    File.write(File.join(@installed, '.git/shaka-update-staging'), "#{stage}\n")
    stage
  end
end

class InstallCodexTowerTakeOverTest < Minitest::Test
  include InstallTakeOverApprovalFixture

  def test_refuses_pending_source_that_changes_while_waiting_for_lock
    output, process = take_over_waiting_for_source { write_pending(@approved) }

    refute_predicate process, :success?, output
    assert_includes output, 'source tower installation has a pending revision'
    assert_equal @approved, JSON.parse(File.read(@record)).fetch('pending_revision')
    assert_unmoved
  end

  def test_refuses_destination_that_advances_while_waiting_for_lock
    prior_record = File.binread(@record)
    output, process = take_over_waiting_for_source { commit(@destination, 'new destination HEAD') }

    refute_predicate process, :success?, output
    assert_includes output, "approved revision is #{@approved}"
    assert_equal prior_record, File.binread(@record)
    assert_unmoved
  end

  def test_recovers_exact_pending_revision_and_preserves_previous_checkout
    pending, staging = prepare_pending_revision
    prior_record = File.binread(@record)
    File.unlink(host_link)

    run_install(@destination, *take_over_args(pending), '--recover-pending')

    assert_healthy_destination(pending)
    assert_retired_source(prior_record, staging)
  end

  def test_refuses_a_host_added_while_waiting_for_the_source_lock
    added = nil
    output, process = take_over_waiting_for_source { added = add_source_host_link }

    refute_predicate process, :success?, output
    assert_includes output, 'Take-over host links differ from the approved inventory'
    assert_equal File.realpath(File.join(@installed, 'skills/shaka')), File.realpath(added)
    assert_path_exists @record
    assert_unmoved
  end

  def test_refuses_different_revision_when_staging_appears_while_waiting_for_source_lock
    prior_record = File.binread(@record)
    commit(@destination, 'new destination HEAD')
    @approved = revision(@destination)
    staging = nil
    output, process = take_over_waiting_for_source { staging = preserve_staging(revision(@installed)) }

    refute_predicate process, :success?, output
    assert_includes output, 'source tower installation has update staging'
    assert_equal prior_record, File.binread(@record)
    assert_path_exists staging
    assert_unmoved
  end

  private

  def take_over_waiting_for_source(&)
    File.open(install_lock(@installed), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX)
      invoke_take_over(lock, &)
    end
  end

  def invoke_take_over(lock)
    installer = File.join(@installed, 'bin/install')
    running = Thread.new { Open3.capture2e(environment, RbConfig.ruby, installer, *take_over_args(@approved)) }
    begin
      wait_for_destination_lock
      yield
    ensure
      lock.flock(File::LOCK_UN)
      result = running.value
    end
    result
  end

  def wait_for_destination_lock
    path = install_lock(@destination)
    Timeout.timeout(40) do
      sleep 0.05 until File.file?(path) && File.open(path, 'r+') { |lock| !lock.flock(File::LOCK_EX | File::LOCK_NB) }
    end
  end

  def install_lock(checkout) = File.join(checkout, '.git/.shaka-install.lock')

  def write_pending(pending)
    record = JSON.parse(File.binread(@record)).merge('pending_revision' => pending)
    File.write(@record, JSON.generate(record))
  end

  def prepare_pending_revision
    commit(@root, 'pending fixture update')
    git('-C', @root, 'push', '-q', @remote, 'HEAD:main')
    [@installed, @destination].each { |checkout| git('-C', checkout, 'pull', '-q', '--ff-only') }
    pending = revision(@destination)
    write_pending(pending)
    [pending, preserve_staging(pending)]
  end
end

class InstallCodexTowerRollbackTest < Minitest::Test
  include InstallTakeOverApprovalFixture

  def test_rollback_preserves_destination_staging_and_keeps_active_links
    stage = preserve_staging(@approved)
    run_install(@destination, *take_over_args(@approved))
    @installed, @destination = @destination, @installed
    output, process = rollback

    refute_predicate process, :success?, output
    assert_includes output, 'take-over destination has update staging'
    assert_path_exists stage
    refute_path_exists File.join(@destination, '.git/shaka-install.json')
    run_install(@installed, '--verify')
  end

  private

  def rollback
    Open3.capture2e(environment, RbConfig.ruby, File.join(@installed, 'bin/install'), *take_over_args(@approved))
  end
end
