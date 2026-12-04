# frozen_string_literal: true

require_relative 'release_install_support'

# Outside Windows the installer's clone keeps the user's Git settings, so core.autocrlf=true would check the
# helper launcher out with a carriage return. The installer refuses before its checkout writes files, and the
# command it prints turns conversion off where Git found it.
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

  # The setting is read inside the new repository, where an include for that repository applies, and the
  # printed command replaces every entry in the file that set it.
  def test_an_include_for_the_new_repository_is_read_and_cleared
    add_setting(gitconfig, 'false')
    repository = File.join(File.realpath(@directory), 'released/')
    File.write(gitconfig, "[includeIf \"gitdir:#{repository}\"]\n\tpath = conversion.gitconfig\n", mode: 'a')
    File.write(File.join(@home, 'conversion.gitconfig'), "[core]\n\tautocrlf = false\n\tautocrlf = true\n")
    run_printed_step(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A value the new repository copies from the Git template outranks every user file, so the step names it.
  def test_a_template_setting_points_at_the_template
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    add_setting(File.join(template, 'config'), 'true')
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    output = assert_clone_refused(*install_release)
    assert_includes output, 'remove core.autocrlf from the config file in your Git template directory'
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
    assert_includes output, "rerun the update: git -C #{File.realpath(@root)} config --local --replace-all " \
                            'core.autocrlf false'
    output
  end

  def assert_clone_refused(output, status)
    refute_predicate status, :success?, output
    assert_includes output, 'Installation would check out Shaka with Windows line endings'
    assert_includes output, 'Found: core.autocrlf=true for '
    assert_empty Dir.children(@installed), 'the refusal left files behind'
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
