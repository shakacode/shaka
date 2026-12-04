# frozen_string_literal: true

require_relative 'release_install_support'

# Outside Windows the installer's clone keeps the user's Git settings, so core.autocrlf=true would check the
# helper launcher out with a carriage return. The installer refuses before it writes anything.
class InstallLineEndingRefusalTest < Minitest::Test
  include ReleaseInstallSupport

  CLONE_STEP = 'rerun the installer: git config --global core.autocrlf input'

  def setup
    skip 'Windows clones turn line-ending conversion off themselves' if Shaka::ExecutableFile.windows?
    super
  end

  def test_a_branch_install_is_refused_before_cloning
    convert_line_endings
    output, status = invoke('--directory', @installed, '--repository', @remote, '--skills-dir', @skills_dir)
    assert_clone_refused(output, status)
  end

  def test_a_release_install_is_refused_before_cloning
    convert_line_endings('yes')
    output, status = install_release
    assert_clone_refused(output, status)
  end

  def test_input_converts_only_on_commit_and_installs
    convert_line_endings('input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The update reads the checkout's own settings, as its merge does, and suggests changing only that checkout.
  def test_an_update_is_refused_until_the_checkout_turns_conversion_off
    official_install
    installed = git('-C', @root, 'rev-parse', 'HEAD').strip
    push_new_commit
    convert_line_endings
    assert_update_refused
    assert_equal installed, git('-C', @root, 'rev-parse', 'HEAD').strip
    git('-C', @root, 'config', 'core.autocrlf', 'false')
    output, status = invoke('--update')
    assert_predicate status, :success?, output
  end

  private

  # The test's global config includes ~/.gitconfig, and the installer runs with HOME set to the fixture home.
  def convert_line_endings(value = 'true')
    FileUtils.mkdir_p(@home)
    File.write(File.join(@home, '.gitconfig'), "[core]\n\tautocrlf = #{value}\n", mode: 'a')
  end

  def assert_update_refused
    output, status = invoke('--update')
    refute_predicate status, :success?, output
    checkout = File.realpath(@root)
    assert_includes output, "Found: core.autocrlf=true for #{checkout}"
    assert_includes output, "rerun the update: git -C #{checkout} config core.autocrlf false"
  end

  def assert_clone_refused(output, status)
    refute_predicate status, :success?, output
    assert_includes output, 'Installation would check out Shaka with Windows line endings'
    assert_includes output, 'Found: core.autocrlf=true in your Git settings'
    assert_includes output, CLONE_STEP
    assert(!File.exist?(@installed) || Dir.empty?(@installed), 'the refusal left files behind')
    refute_path_exists @destination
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
