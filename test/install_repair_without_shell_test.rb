# frozen_string_literal: true

require 'shellwords'
require_relative 'official_install_support'
require 'shaka/install/repair_step'

# `install --repair` runs its steps with no shell, which a PowerShell user's PATH lacks. A stand-in `sh`
# first on PATH records a call and fails it. On Windows the product check's PATH has no sh at all.
class InstallRepairWithoutShellTest < Minitest::Test
  include OfficialInstallSupport

  def setup
    super
    @shim = File.join(@directory, 'shim')
    FileUtils.mkdir_p(@shim)
    File.write(File.join(@shim, 'sh'), "#!/bin/sh\necho called > #{Shellwords.escape(called)}\nexit 97\n")
    File.chmod(0o755, File.join(@shim, 'sh'))
  end

  def test_a_missing_link_comes_back_through_the_installer
    install_for_codex
    File.unlink(skill_link)
    assert_includes repaired, 'Repairing B9'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_link_to_nothing_points_at_its_owner_again
    install_for_codex
    File.unlink(skill_link)
    File.symlink(File.join(@directory, 'gone/skills/shaka'), skill_link)
    assert_includes repaired, 'ln -sfn'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_record_is_renamed_to_a_utc_stamped_name
    record = write('a record.json', '{}')
    retired = File.join(@directory, 'a record.retired-')
    stamped = "#{Shellwords.escape(retired)}#{Shaka::Install::RepairStep::STAMP}.json"
    assert_equal ['', true], step("mv -n #{Shellwords.escape(record)} #{stamped}")
    refute_path_exists record
    assert_equal(['{}'], Dir.glob("#{retired}????????T??????Z.json").map { File.read(it) })
  end

  def test_a_rename_never_replaces_a_file
    from = write('new.json', 'new')
    kept = write('kept.json', 'kept')
    refute step("mv -n #{Shellwords.escape(from)} #{Shellwords.escape(kept)}").last
    assert_equal(%w[new kept], [from, kept].map { File.read(it) })
  end

  def test_a_link_this_process_cannot_create_leaves_the_old_link
    link = File.join(@directory, 'link')
    File.symlink(@source, link)
    without_symlinks { refute step("ln -sfn #{Shellwords.escape(@root)} #{Shellwords.escape(link)}").last }
    assert_equal @source, File.readlink(link)
  end

  def test_a_folder_at_the_link_path_is_left_alone
    folder = File.join(@directory, 'folder')
    FileUtils.mkdir_p(folder)
    refute step("ln -sfn #{Shellwords.escape(@root)} #{Shellwords.escape(folder)}").last
    assert_empty Dir.children(folder)
  end

  # Git on Windows reads git_dir as GIT_DIR, and the settings a fetch needs stay in any case.
  def test_git_variables_are_cleared_whatever_their_case
    names = %w[GIT_DIR git_dir Git_Work_Tree GIT_SSH git_ssh_command GIT_CONFIG_GLOBAL PATH]
    assert_equal %w[GIT_DIR git_dir Git_Work_Tree GIT_CONFIG_GLOBAL].to_h { [it, nil] },
                 Shaka::Install::RepairStep.environment(names)
  end

  def test_a_failed_command_stops_the_commands_after_it
    record = write('record.json', '{}')
    output, success = step("git -C #{Shellwords.escape(File.join(@directory, 'absent'))} rev-parse HEAD && " \
                           "mv -n #{Shellwords.escape(record)} #{Shellwords.escape("#{record}.moved")}")
    refute success
    assert_includes output, 'absent'
    assert_path_exists record
  end

  def test_a_command_repair_does_not_know_is_refused_instead_of_run
    output, success = step('rm -rf /nonexistent')
    refute success
    assert_includes output, 'rm -rf /nonexistent'
  end

  private

  # As for a Windows account that may not create links.
  def without_symlinks
    create = File.method(:symlink)
    File.define_singleton_method(:symlink) { |*| raise Errno::EPERM }
    yield
  ensure
    File.define_singleton_method(:symlink, create)
  end

  def write(name, text) = File.join(@directory, name).tap { File.write(it, text) }

  def step(command) = Shaka::Install::RepairStep.new(command).call

  def install_for_codex = installed('--directory', @root, '--repository', @remote, '--agent', 'codex')

  def repaired
    installed('--repair').tap { refute_path_exists called, 'repair ran sh' }
  end

  def installed(*) = invoke(*).tap { |output, status| assert_predicate status, :success?, output }.first

  def invoke(*)
    path = [@shim, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
    Open3.capture2e({ 'HOME' => @home, 'PATH' => path }, RbConfig.ruby, @installer, *)
  end

  def called = File.join(@directory, 'sh-called')
  def skill_link = File.join(@home, '.agents/skills/shaka')
end
