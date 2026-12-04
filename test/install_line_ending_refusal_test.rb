# frozen_string_literal: true

require_relative 'release_install_support'

# Outside Windows the installer's clone keeps the user's Git settings, so core.autocrlf=true would check the
# helper launcher out with a carriage return. The installer refuses before Git writes files, and the command
# it prints turns conversion off where Git found it.
class InstallLineEndingRefusalTest < Minitest::Test
  include ReleaseInstallSupport

  # super first, so the inherited teardown has the directories it removes.
  def setup
    super
    skip 'Windows clones turn line-ending conversion off themselves' if Shaka::ExecutableFile.windows?
  end

  def test_a_branch_install_is_refused_until_the_printed_command_runs
    add_setting(gitconfig, 'true')
    install = ['--directory', @installed, '--repository', @remote, '--skills-dir', @skills_dir]
    run_printed_step(assert_clone_refused(*invoke(*install)))
    output, status = invoke(*install)
    assert_predicate status, :success?, output
  end

  # The command edits the included file that set the value, so the earlier false cannot hide it again.
  def test_a_release_install_names_the_included_file_that_wins
    add_setting(gitconfig, 'false')
    File.write(gitconfig, "[include]\n\tpath = conversion.gitconfig\n", mode: 'a')
    add_setting(File.join(@home, 'conversion.gitconfig'), 'yes')
    output = assert_clone_refused(*install_release)
    assert_includes output, 'conversion.gitconfig'
    run_printed_step(output)
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A branch clone reads GIT_CONFIG_GLOBAL, but a release's checkout clears it and reads ~/.gitconfig.
  def test_each_install_reads_the_settings_its_own_checkout_uses
    add_setting(gitconfig, 'true')
    add_setting(alternate = File.join(@home, 'alternate.gitconfig'), 'input')
    environment = { 'HOME' => @home, 'GIT_CONFIG_GLOBAL' => alternate }
    output, status = Open3.capture2e(environment, RbConfig.ruby, @installer, '--directory', @installed,
                                     '--repository', @remote, '--release', '0.1.0.pre.1', '--skills-dir', @skills_dir)
    assert_clone_refused(output, status)
    output, status = Open3.capture2e(environment, RbConfig.ruby, @installer, '--directory', @installed,
                                     '--repository', @remote, '--skills-dir', @skills_dir)
    assert_predicate status, :success?, output
  end

  def test_input_converts_only_on_commit_and_installs
    add_setting(gitconfig, 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The update reads the checkout's own settings, as its merge does, and changes only that checkout.
  def test_an_update_is_refused_until_the_checkout_turns_conversion_off
    official_install
    installed = git('-C', @root, 'rev-parse', 'HEAD').strip
    push_new_commit
    add_setting(gitconfig, 'true')
    output = refused_update
    assert_equal installed, git('-C', @root, 'rev-parse', 'HEAD').strip
    run_printed_step(output)
    output, status = invoke('--update')
    assert_predicate status, :success?, output
  end

  private

  # The test's global config includes ~/.gitconfig, and the installer runs with HOME set to the fixture home.
  def gitconfig = File.join(FileUtils.mkdir_p(@home).first, '.gitconfig')

  def add_setting(file, value) = File.write(file, "[core]\n\tautocrlf = #{value}\n", mode: 'a')

  def run_printed_step(output)
    command = output[/rerun (?:the installer|the update): (.+)$/, 1]
    _, status = Open3.capture2e({ 'HOME' => @home }, 'sh', '-c', command)
    assert_predicate status, :success?, command
  end

  def refused_update
    output, status = invoke('--update')
    refute_predicate status, :success?, output
    assert_includes output, "rerun the update: git -C #{File.realpath(@root)} config core.autocrlf false"
    output
  end

  def assert_clone_refused(output, status)
    refute_predicate status, :success?, output
    assert_includes output, 'Installation would check out Shaka with Windows line endings'
    assert_includes output, 'Found: core.autocrlf=true in your Git settings'
    assert(!File.exist?(@installed) || Dir.empty?(@installed), 'the refusal left files behind')
    refute_path_exists @destination
    output
  end

  def push_new_commit
    clone = File.join(@directory, 'upstream')
    git('clone', '-q', @remote, clone)
    File.write(File.join(clone, 'NEW.md'), "new\n")
    git('-C', clone, 'add', '.')
    git('-C', clone, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'next')
    git('-C', clone, 'push', '-q', 'origin', 'main')
  end
end
