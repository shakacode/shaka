# frozen_string_literal: true

require 'shellwords'
require 'tmpdir'
require_relative 'test_helper'
require 'shaka/install/repair_step'

# A folder holding an old and a new link target, and one printed repair command run without a shell.
module RepairStepFixture
  def setup
    @directory = File.realpath(Dir.mktmpdir('shaka-repair-step'))
    @old, @new = %w[old new].map { |name| File.join(@directory, name).tap { FileUtils.mkdir_p(it) } }
  end

  def teardown = FileUtils.remove_entry(@directory)

  private

  def relink(link, **)
    command = "ln -sfn #{Shellwords.escape(@new)} #{Shellwords.escape(link)}"
    Shaka::Install::RepairStep.new(command, **).call
  end

  def step(command) = Shaka::Install::RepairStep.new(command).call
end

# What the rename, the installer, and an unknown command do, and what they leave behind when refused.
class InstallRepairStepTest < Minitest::Test
  include RepairStepFixture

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

  def test_a_failed_rename_gives_back_the_name_it_claimed
    retired = File.join(@directory, 'retired.json')
    refute step("mv -n #{Shellwords.escape(File.join(@directory, 'absent.json'))} #{Shellwords.escape(retired)}").last
    refute_path_exists retired
  end

  # A take-over can retire the record to the claimed name before repair's own rename finds it gone.
  def test_a_failed_rename_keeps_a_record_a_take_over_retired_to_that_name
    record = write('record.json', '{}')
    retired = File.join(@directory, 'record.retired.json')
    original = File.method(:rename)
    File.define_singleton_method(:rename) { |from, to| original.call(from, to) && raise(Errno::ENOENT, from) }
    refute step("mv -n #{Shellwords.escape(record)} #{Shellwords.escape(retired)}").last
    assert_equal '{}', File.read(retired)
  ensure
    File.define_singleton_method(:rename, original)
  end

  def test_a_folder_at_the_link_path_is_left_alone
    folder = File.join(@directory, 'folder')
    FileUtils.mkdir_p(folder)
    refute step("ln -sfn #{Shellwords.escape(@new)} #{Shellwords.escape(folder)}").last
    assert_empty Dir.children(folder)
  end

  # Git on Windows reads git_dir as GIT_DIR, and the settings a fetch needs stay in any case.
  def test_git_variables_are_cleared_whatever_their_case
    names = %w[GIT_DIR git_dir Git_Work_Tree GIT_SSH git_ssh_command GIT_CONFIG_GLOBAL PATH]
    assert_equal %w[GIT_DIR git_dir Git_Work_Tree GIT_CONFIG_GLOBAL].to_h { [it, nil] },
                 Shaka::Install::RepairStep.environment(names)
  end

  # Status reads the checkout without the same variables, so it diagnoses the checkout repair changes.
  def test_status_clears_git_variables_whatever_their_case
    names = %w[GIT_DIR git_dir Git_Work_Tree GIT_SSH PATH]
    assert_equal %w[GIT_DIR git_dir Git_Work_Tree GIT_SSH].to_h { [it, nil] },
                 Shaka::Install::CheckoutGit.environment([], names)
  end

  def test_a_failed_command_stops_the_commands_after_it
    record = write('record.json', '{}')
    output, success = step("git -C #{Shellwords.escape(File.join(@directory, 'absent'))} rev-parse HEAD && " \
                           "mv -n #{Shellwords.escape(record)} #{Shellwords.escape("#{record}.moved")}")
    refute success
    assert_includes output, 'absent'
    assert_path_exists record
  end

  def test_an_installer_that_is_not_executable_is_refused_instead_of_run
    output, success = step(Shellwords.escape(installer('', 0o644)))
    refute success
    assert_includes output, 'may not execute'
    refute_path_exists ran
  end

  def test_an_installer_another_user_alone_may_execute_is_refused
    path = installer('', 0o744)
    allowed = File.method(:executable?)
    File.define_singleton_method(:executable?) { |_| false }
    refute step(Shellwords.escape(path)).last
    refute_path_exists ran
  ensure
    File.define_singleton_method(:executable?, allowed)
  end

  def test_an_executable_installer_runs_under_this_ruby
    assert_equal ['', true], step("#{Shellwords.escape(installer("#!/usr/bin/env ruby\n", 0o755))} --update")
    assert_equal '--update', File.read(ran)
  end

  def test_a_command_repair_does_not_know_is_refused_instead_of_run
    output, success = step('rm -rf /nonexistent')
    refute success
    assert_includes output, 'rm -rf /nonexistent'
  end

  private

  # A stand-in bin/install that records its arguments.
  def installer(first_line, mode)
    path = File.join(@directory, 'bin/install')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#{first_line}File.write(#{ran.inspect}, ARGV.join(' '))\n")
    File.chmod(mode, path)
    path
  end

  def ran = File.join(@directory, 'installer-ran')

  def write(name, text) = File.join(@directory, name).tap { File.write(it, text) }
end

# What replacing a link leaves behind when a step of it fails.
class InstallRepairStepLinkTest < Minitest::Test
  include RepairStepFixture

  def test_a_link_this_process_cannot_create_leaves_the_old_link
    link = old_link
    failing(:symlink) { refute relink(link).last }
    assert_equal @old, File.readlink(link)
  end

  def test_a_link_already_at_the_staging_path_is_left_alone
    link = old_link
    File.symlink(@new, staged(link))
    refute relink(link).last
    assert_equal([@old, @new], [link, staged(link)].map { File.readlink(it) })
  end

  def test_a_refused_rename_leaves_the_old_link_and_no_staged_one
    link = old_link
    failing(:rename) { refute relink(link).last }
    assert_equal @old, File.readlink(link)
    refute File.symlink?(staged(link))
  end

  # Windows refuses a rename over a link to a folder, so there the old link goes first.
  def test_on_windows_a_refused_rename_works_once_the_old_link_is_gone
    link = old_link
    failing(:rename, 1) { assert relink(link, windows: true).last }
    assert_equal @new, File.readlink(link)
  end

  def test_on_windows_the_old_link_comes_back_when_the_rename_still_fails
    link = old_link
    failing(:rename) { refute relink(link, windows: true).last }
    assert_equal @old, File.readlink(link)
    refute File.symlink?(staged(link))
  end

  private

  # Makes File.symlink or File.rename fail TIMES times, as for a Windows account that may not create links.
  def failing(name, times = Float::INFINITY)
    original = File.method(name)
    File.define_singleton_method(name) { |*paths| (times -= 1).negative? ? original.call(*paths) : raise(Errno::EPERM) }
    yield
  ensure
    File.define_singleton_method(name, original)
  end

  def old_link = File.join(@directory, 'link').tap { File.symlink(@old, it) }
  def staged(link) = "#{link}.shaka-repair-#{Process.pid}"
end
