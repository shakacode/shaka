# frozen_string_literal: true

require_relative 'release_install_support'

# Outside Windows the installer's clone keeps the user's Git settings, so core.autocrlf=true would check the
# helper launcher out with a carriage return. The installer refuses before its checkout writes files and names
# the file Git read the setting from; turning it off there lets the rerun succeed.
class InstallLineEndingRefusalTest < Minitest::Test
  include ReleaseInstallSupport

  # super first, so the inherited teardown has the directories it removes.
  def setup
    super
    skip 'Windows clones turn line-ending conversion off themselves' if Shaka::ExecutableFile.windows?
  end

  def test_a_branch_install_is_refused_until_the_named_file_turns_it_off
    add_setting(gitconfig, 'true')
    install = ['--directory', @installed, '--repository', @remote, '--skills-dir', @skills_dir]
    turn_off_named_file(assert_clone_refused(*invoke(*install)))
    output, status = invoke(*install)
    assert_predicate status, :success?, output
  end

  # The included file that set the value is the one named, not the file that includes it.
  def test_a_release_install_names_the_included_file_that_wins
    add_setting(gitconfig, 'false')
    File.write(gitconfig, "[include]\n\tpath = conversion.gitconfig\n", mode: 'a')
    add_setting(File.join(@home, 'conversion.gitconfig'), 'yes')
    output = assert_clone_refused(*install_release)
    turn_off_named_file(output)
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The setting is read inside the new repository, where an include for that repository applies.
  def test_an_include_for_the_new_repository_is_read_and_cleared
    add_setting(gitconfig, 'false')
    repository = File.join(File.realpath(@directory), 'released/')
    File.write(gitconfig, "[includeIf \"gitdir:#{repository}\"]\n\tpath = conversion.gitconfig\n", mode: 'a')
    File.write(File.join(@home, 'conversion.gitconfig'), "[core]\n\tautocrlf = false\n\tautocrlf = true\n")
    turn_off_named_file(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A value the new repository copies from the Git template outranks every user file, so the step names it.
  # Setting the template's value, not removing it, keeps an account-wide true from taking over on the rerun.
  def test_a_template_setting_points_at_the_template
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    add_setting(gitconfig, 'true')
    add_setting(File.join(template, 'config'), 'true')
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    output = assert_clone_refused(*install_release)
    assert_includes output, 'set core.autocrlf to input or false in your Git template'
    git('config', '--file', File.join(template, 'config'), '--replace-all', 'core.autocrlf', 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A file the template includes outlives the removed .git, so the refusal names it instead of the template.
  def test_a_file_the_template_includes_is_named
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    add_setting(conversion = File.join(@home, 'conversion.gitconfig'), 'true')
    File.write(File.join(template, 'config'), "[include]\n\tpath = #{conversion}\n")
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    turn_off_named_file(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  def test_input_converts_only_on_commit_and_installs
    add_setting(gitconfig, 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The update reads the checkout's own settings, as its merge does.
  def test_an_update_is_refused_until_the_checkout_turns_conversion_off
    official_install
    installed = git('-C', @root, 'rev-parse', 'HEAD').strip
    push_new_commit
    add_setting(gitconfig, 'true')
    output = refused_update
    assert_equal installed, git('-C', @root, 'rev-parse', 'HEAD').strip
    turn_off_named_file(output)
    output, status = invoke('--update')
    assert_predicate status, :success?, output
  end

  private

  # The test's global config includes ~/.gitconfig, and the installer runs with HOME set to the fixture home.
  def gitconfig = File.join(FileUtils.mkdir_p(@home).first, '.gitconfig')

  def add_setting(file, value) = File.write(file, "[core]\n\tautocrlf = #{value}\n", mode: 'a')

  # Does what the refusal says, in the file it names; --replace-all clears a file with several entries.
  def turn_off_named_file(output)
    file = output[/set core\.autocrlf to input or false in (.+), then rerun/, 1]
    assert file, output
    git('config', '--file', file, '--replace-all', 'core.autocrlf', 'input')
  end

  def refused_update
    output, status = invoke('--update')
    refute_predicate status, :success?, output
    assert_includes output, "Found: core.autocrlf=true for #{File.realpath(@root)}"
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
