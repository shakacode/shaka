# frozen_string_literal: true

require_relative 'official_take_over_support'

# Concurrent take-overs and installs wait for each other instead of undoing or deadlocking.
class OfficialTakeOverLockingTest < Minitest::Test
  include OfficialTakeOverSupport

  # Each runs from a checkout that owns some links, so each finds the other as the owner.
  def test_opposite_take_overs_finish
    install_opposite_owners
    pids = [@root, @second].map { |directory| spawn_installer('--directory', directory, '--take-over') }
    assert_equal [true, true], finished(pids), installer_logs
  end

  # A take-over waiting for one checkout lock must not hold the other, or two opposite ones deadlock.
  def test_a_waiting_take_over_holds_no_checkout_lock
    install_opposite_owners
    File.open(File.join(@second, '.git/.shaka-install.lock'), File::RDWR) do |lock|
      lock.flock(File::LOCK_EX)
      pid = spawn_installer('--directory', @root, '--take-over')
      sleep 3
      assert File.open(File.join(@root, '.git/.shaka-install.lock'), File::RDWR) { |own| own.flock(File::LOCK_EX | File::LOCK_NB) }
      lock.flock(File::LOCK_UN)
      assert_equal [true], finished([pid]), installer_logs
    end
  end

  def test_take_over_switches_no_host_until_it_holds_every_host_lock
    install_two_hosts
    pid = hold_last_host_lock
    assert_equal [true], finished([pid]), installer_logs
    assert_links_point_at(@second)
  end

  private

  # The first checkout owns the Codex link and the second owns the Claude link.
  def install_opposite_owners
    git('clone', '-q', '--branch', 'main', @remote, @second)
    [[@root, 'codex'], [@second, 'claude']].each do |directory, agent|
      output, status = invoke('--directory', directory, '--repository', @remote, '--agent', agent)
      assert_predicate status, :success?, output
    end
  end

  # The installer must reach the first host lock before we release the last one.
  def hold_last_host_lock
    pid = nil
    with_last_host_lock do |first|
      pid = spawn_installer('--directory', @second, '--take-over')
      wait_for_host_lock(first)
      assert_links_point_at(@root)
    end
    pid
  rescue Minitest::Assertion, StandardError
    stop(pid) if pid
    raise
  end

  def host_lock_paths
    [@destination, @claude].map { |link| File.join(File.realpath(File.dirname(link)), '.shaka-install.lock') }.sort
  end

  def with_last_host_lock
    first, last = host_lock_paths
    File.open(last, File::RDWR) do |lock|
      lock.flock(File::LOCK_EX)
      yield first
    end
  end

  def wait_for_host_lock(path)
    wait_for { File.open(path, File::RDWR) { |lock| !lock.flock(File::LOCK_EX | File::LOCK_NB) } }
  end

  # Keeps each child's output so a failure on another machine shows why the installer stopped.
  def spawn_installer(*)
    log = File.join(@directory, "installer-#{Dir.glob(File.join(@directory, 'installer-*.log')).size}.log")
    Process.spawn({ 'HOME' => @home }, RbConfig.ruby, @installer, *, %i[out err] => log)
  end

  def installer_logs = Dir.glob(File.join(@directory, 'installer-*.log')).map { |log| File.read(log) }.join("\n")

  # Exit success of each process, or a failed assertion after a minute so a deadlock cannot hang the suite.
  def finished(pids)
    statuses = {}
    wait_for { statuses.merge!(reaped(pids - statuses.keys)).size == pids.size }
    pids.map { |pid| statuses.fetch(pid).success? }
  ensure
    (pids - statuses.keys).each { |pid| stop(pid) }
  end

  def reaped(pids) = pids.filter_map { |pid| Process.wait2(pid, Process::WNOHANG) }.to_h

  def stop(pid)
    Process.kill('KILL', pid)
    Process.wait(pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  end
end
