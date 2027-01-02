# frozen_string_literal: true

require 'shellwords'
require 'tmpdir'
require_relative 'test_helper'
require 'shaka/install/checkout'
require 'shaka/install/direct_source'
require 'shaka/install/link_replacement'
require 'shaka/install/links'
require 'shaka/install/release_checkout'
require 'shaka/install/repair_step'
require 'shaka/install/status_checkout'
require 'shaka/install/tree'

# A folder holding an old and a new link target, and one printed repair command run as on Windows.
module RepairStepFixture
  def setup
    @directory = File.realpath(Dir.mktmpdir('shaka-repair-step'))
    @old, @new = %w[old new].map { |name| File.join(@directory, name).tap { FileUtils.mkdir_p(it) } }
  end

  def teardown = FileUtils.remove_entry(@directory)

  private

  def relink(link)
    command = "ln -sfn #{Shellwords.escape(@new)} #{Shellwords.escape(link)}"
    Shaka::Install::RepairStep.new(command, windows: true).call
  end

  def step(command) = Shaka::Install::RepairStep.new(command, windows: true).call

  # Makes File.symlink or File.rename fail TIMES times, as for a Windows account that may not create links.
  def failing(name, times = Float::INFINITY, error = Errno::EPERM)
    original = File.method(name)
    File.define_singleton_method(name) { |*paths| (times -= 1).negative? ? original.call(*paths) : raise(error) }
    yield
  ensure
    File.define_singleton_method(name, original)
  end

  def failing_sequence(name, errors)
    queue = errors.dup
    original = File.method(name)
    File.define_singleton_method(name) { |*paths| queue.empty? ? original.call(*paths) : raise(queue.shift) }
    yield
  ensure
    File.define_singleton_method(name, original)
  end
end

# What the installer, a link to a folder, and other commands do, and what they leave behind when refused.
class InstallRepairStepTest < Minitest::Test
  include RepairStepFixture

  def test_off_windows_the_command_runs_through_sh
    skip 'The Windows product check has no sh' if Shaka::ExecutableFile.windows?
    assert_equal ["one\ntwo\n", true], Shaka::Install::RepairStep.new('echo one && echo two', windows: false).call
  end

  # Retiring an orphan record is rare, and a rename without a shell cannot refuse a name a concurrent
  # take-over claims, so on Windows the person runs it.
  def test_on_windows_a_record_rename_is_left_to_the_person
    record = write('record.json', '{}')
    command = "mv -n #{Shellwords.escape(record)} #{Shellwords.escape(@directory)}/r$(date -u +%Y%m%dT%H%M%SZ).json"
    output, success = step(command)
    refute success
    assert_includes output, "run it yourself: #{command}\n"
    assert_equal ['record.json'], Dir.children(@directory).grep(/record|retired/)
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
    link = File.join(@directory, 'link')
    output, success = step("git -C #{Shellwords.escape(File.join(@directory, 'absent'))} rev-parse HEAD && " \
                           "ln -sfn #{Shellwords.escape(@new)} #{Shellwords.escape(link)}")
    refute success
    assert_includes output, 'absent'
    refute File.symlink?(link)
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

  # On Windows, repair runs the installer under the running Ruby rather than PATH's.
  def test_missing_ruby_guidance_matches_how_repair_picks_ruby
    windows = Shaka::Install::StatusCheckout.new(@directory, {}, windows: true).send(:ruby)
    posix = Shaka::Install::StatusCheckout.new(@directory, {}, windows: false).send(:ruby)
    assert_includes windows['detail'], 'with the Ruby 3.4 or later you want recorded'
    assert_includes posix['detail'], 'with Ruby 3.4 or later first on PATH'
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

  # Windows refuses a rename over a link to a folder, so there the old link goes first.
  def test_on_windows_a_refused_rename_works_once_the_old_link_is_gone
    link = old_link
    failing(:rename, 1) { assert relink(link).last }
    assert_equal @new, File.readlink(link)
  end

  def test_on_windows_the_old_link_comes_back_when_the_rename_still_fails
    link = old_link
    failing(:rename) { refute relink(link).last }
    assert_equal @old, File.readlink(link)
    refute File.symlink?(staged(link))
  end

  private

  def old_link = File.join(@directory, 'link').tap { File.symlink(@old, it) }
  def staged(link) = "#{link}.shaka-repair-#{Process.pid}"
end

# Shared LinkReplacement behavior across Links, Windows swap rollback, and POSIX atomicity.
class InstallLinkReplacementTest < Minitest::Test
  include RepairStepFixture

  # Links#replace_link shares LinkReplacement, so take-over switches links on Windows too.
  def test_links_replace_falls_back_when_rename_over_existing_link_fails
    skills, old_pkg, new_pkg = link_packages
    link = File.join(skills, 'shaka')
    File.symlink(File.join(old_pkg, 'skills/shaka'), link)
    linker = Shaka::Install::Links.new(skills, File.join(@directory, 'managed'), old_pkg, ['shaka'])

    capture_io { with_windows(true) { failing(:rename, 1, Errno::EACCES) { linker.switch_locked(new_pkg) } } }
    assert_equal File.join(new_pkg, 'skills/shaka'), File.readlink(link)
  end

  def test_links_replace_restores_old_link_and_cleans_staged_when_rename_keeps_failing
    skills, old_pkg, new_pkg = link_packages
    link = File.join(skills, 'shaka')
    original = File.join(old_pkg, 'skills/shaka')
    File.symlink(original, link)
    linker = Shaka::Install::Links.new(skills, File.join(@directory, 'managed'), old_pkg, ['shaka'])

    assert_raises(Errno::EACCES) do
      with_windows(true) { failing(:rename, Float::INFINITY, Errno::EACCES) { linker.switch_locked(new_pkg) } }
    end
    assert_equal original, File.readlink(link)
    assert_equal ['shaka'], Dir.children(skills)
  end

  def test_links_replace_restores_old_link_on_interrupt_during_windows_swap
    skills, old_pkg, new_pkg = link_packages
    link = File.join(skills, 'shaka')
    original = File.join(old_pkg, 'skills/shaka')
    File.symlink(original, link)
    linker = Shaka::Install::Links.new(skills, File.join(@directory, 'managed'), old_pkg, ['shaka'])

    assert_raises(Interrupt) do
      with_windows(true) { failing_sequence(:rename, [Errno::EACCES, Interrupt]) { linker.switch_locked(new_pkg) } }
    end
    assert_equal original, File.readlink(link)
    assert_equal ['shaka'], Dir.children(skills)
  end

  def test_link_replacement_keeps_posix_atomic_without_unlinking
    link = File.join(@directory, 'link').tap { File.symlink(@old, it) }
    staged = File.join(@directory, 'staged-posix').tap { File.symlink(@new, it) }
    unlinked = recording_unlinks do
      assert_raises(Errno::EACCES) do
        failing(:rename, 1, Errno::EACCES) { Shaka::Install::LinkReplacement.replace(staged, link, windows: false) }
      end
    end
    refute_includes unlinked, link
    assert_equal @old, File.readlink(link)
  end

  def test_link_replacement_never_unlinks_a_real_directory
    folder = File.join(@directory, 'real-folder').tap { FileUtils.mkdir_p(it) }
    staged = File.join(@directory, 'staged-link').tap { File.symlink(@new, it) }

    assert_raises(Errno::EACCES) do
      failing(:rename, 1, Errno::EACCES) { Shaka::Install::LinkReplacement.replace(staged, folder, windows: true) }
    end
    assert File.directory?(folder)
    refute File.symlink?(folder)
  end

  private

  def with_windows(value)
    original = Shaka::ExecutableFile.method(:windows?)
    Shaka::ExecutableFile.define_singleton_method(:windows?) { value }
    yield
  ensure
    Shaka::ExecutableFile.define_singleton_method(:windows?, original)
  end

  def recording_unlinks
    paths = []
    original = File.method(:unlink)
    File.define_singleton_method(:unlink) { |*args| paths.concat(args) && original.call(*args) }
    yield
    paths
  ensure
    File.define_singleton_method(:unlink, original)
  end

  def link_packages
    skills = File.join(@directory, 'host-skills').tap { FileUtils.mkdir_p(it) }
    old_pkg, new_pkg = %w[old-pkg new-pkg].map do |name|
      File.join(@directory, name).tap { FileUtils.mkdir_p(File.join(it, 'skills/shaka')) }
    end
    [skills, old_pkg, new_pkg]
  end
end

# DirectSource mismatch diagnostics and Windows update line-ending preservation.
class InstallWindowsLineEndingTest < Minitest::Test
  include RepairStepFixture

  # DirectSource reports concrete mismatch reasons, including CRLF conversion under core.autocrlf=true.
  def test_direct_source_reports_crlf_blob_mismatch_under_autocrlf
    worktree = crlf_worktree
    tree = Shaka::Install::Tree.new(['shaka'], source_root: worktree)
    error = assert_raises(ArgumentError) do
      Shaka::Install::DirectSource.new(worktree, ['shaka'], tree).identity(tree.hash(worktree))
    end
    assert_includes error.message, 'Installation files differ from the checkout revision'
    assert_includes error.message, 'file bytes differ from HEAD with CRLF line endings'
    assert_includes error.message, 'skills/shaka/SKILL.md'
  end

  def test_direct_source_reports_git_hash_failure_without_claiming_byte_diff
    repo = committed_skill_repo
    tree = Shaka::Install::Tree.new(['shaka'], source_root: repo)
    source = Class.new(Shaka::Install::DirectSource) do
      private

      def git_raw(*args) = args.first == 'hash-object' ? nil : super
    end.new(repo, ['shaka'], tree)
    error = assert_raises(ArgumentError) { source.identity(tree.hash(repo)) }

    assert_includes error.message, 'could not hash skill files with Git'
    refute_includes error.message, 'file bytes differ'
  end

  # On Windows, CheckoutGit#stage and #advance keep stored LF bytes even under core.autocrlf=true.
  def test_windows_update_staging_and_merge_keep_lf_under_autocrlf
    repo, candidate = repo_with_incoming_commit
    git(repo, 'config', 'core.autocrlf', 'true')
    checkout = Shaka::Install::Checkout.new(repo)
    with_windows_checkout_config do
      checkout.send(:stage, candidate) do |staged_dir|
        assert_equal "updated\n", File.binread(File.join(staged_dir, 'skills/shaka/SKILL.md'))
      end
      checkout.send(:advance, candidate)
    end
    assert_equal "updated\n", File.binread(File.join(repo, 'skills/shaka/SKILL.md'))
  end

  private

  def crlf_worktree
    repo = committed_skill_repo
    git(repo, 'config', 'core.autocrlf', 'true')
    File.join(@directory, 'crlf-worktree').tap { |dir| git(repo, 'worktree', 'add', '-q', '--detach', dir, 'HEAD') }
  end

  def with_windows_checkout_config
    original = Shaka::Install::ReleaseCheckout.method(:checkout_config)
    config = Shaka::Install::ReleaseCheckout::WINDOWS_CHECKOUT_CONFIG
    Shaka::Install::ReleaseCheckout.define_singleton_method(:checkout_config) { |**| config }
    yield
  ensure
    Shaka::Install::ReleaseCheckout.define_singleton_method(:checkout_config, original)
  end

  def committed_skill_repo
    repo = File.join(@directory, 'skill-repo')
    write_skill_files(repo)
    git(repo, 'init', '-q', '-b', 'main')
    git(repo, '-c', 'core.autocrlf=false', 'add', '.')
    git(repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'init')
    repo
  end

  def write_skill_files(repo)
    FileUtils.mkdir_p([File.join(repo, 'skills/shaka/scripts'), File.join(repo, 'skills/shaka/lib/shaka')])
    File.binwrite(File.join(repo, '.gitattributes'), "skills/shaka/scripts/shaka -text\n")
    File.binwrite(File.join(repo, 'skills/shaka/SKILL.md'), "hello\n")
    File.binwrite(File.join(repo, 'skills/shaka/scripts/shaka'), "#!/usr/bin/env ruby\n")
    File.chmod(0o755, File.join(repo, 'skills/shaka/scripts/shaka'))
    File.binwrite(File.join(repo, 'skills/shaka/scripts/shaka.rb'), '')
    File.binwrite(File.join(repo, 'skills/shaka/lib/shaka/ruby_requirement.rb'), '')
    File.binwrite(File.join(repo, 'skills/shaka/lib/shaka/version.rb'), "module Shaka\n  VERSION = '1.0.0'\nend\n")
  end

  def repo_with_incoming_commit
    repo = committed_skill_repo
    git(repo, 'checkout', '-qb', 'incoming')
    File.binwrite(File.join(repo, 'skills/shaka/SKILL.md'), "updated\n")
    git(repo, '-c', 'core.autocrlf=false', '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
        'commit', '-qam', 'update')
    candidate = git(repo, 'rev-parse', 'HEAD').strip
    git(repo, 'checkout', '-q', 'main')
    [repo, candidate]
  end

  def git(repo, *)
    output, status = Open3.capture2e('git', '-C', repo, *)
    assert_predicate status, :success?, output
    output
  end
end
