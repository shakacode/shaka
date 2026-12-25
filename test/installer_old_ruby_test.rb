# frozen_string_literal: true

require_relative 'install_support'
require 'shellwords'

# bin/install starts through `env ruby`, so only a different Ruby gets past its refusal;
# SHAKA_RUBY, which only the helper's launcher reads, would not.
class InstallerOldRubyTest < Minitest::Test
  include InstallTestSupport
  # The old Ruby is an ordinary one, whose RubyGems loads rbconfig before the shim changes the version.
  include WithRubyGems

  PLACEHOLDER = %r{\A/path/to/ruby-3\.4/bin/ruby }
  ADD_ARGUMENTS = ' and adding your original arguments'

  # Windows CreateProcess cannot start a script through its shebang.
  def setup = WINDOWS ? skip('Windows cannot start bin/install through its shebang') : super
  def teardown = (super if @directory)

  def test_following_the_printed_command_with_ruby_3_4_reaches_the_installer
    # The space shows the printed command quotes each argument.
    arguments = ['--status', '--directory', File.join(@directory, 'my project')]
    command = refusal(*arguments)
    assert_empty @advice
    assert_equal [@installer, *arguments], Shellwords.split(command).drop(1)

    output, status = Open3.capture2e(environment, 'sh', '-c',
                                     command.sub(PLACEHOLDER, "#{Shellwords.escape(RbConfig.ruby)} "))
    assert_predicate status, :success?, output
    assert_includes output, 'Shaka install state:'
  end

  # Refusals are pasted into PRs, so an argument that could hold URL credentials is not repeated.
  def test_arguments_that_could_hold_credentials_are_left_to_the_reader
    command = refusal('--repo=https://person:s3cret@example.com/a.git', '--status')
    assert_equal ADD_ARGUMENTS, @advice
    assert_equal [@installer], Shellwords.split(command).drop(1)
    command = refusal('--repository', 'data:text/plain,token=s3cret')
    assert_equal ADD_ARGUMENTS, @advice
    assert_equal [@installer], Shellwords.split(command).drop(1)
  end

  # Before this change the refusal never read the arguments; one Ruby cannot match must not hide it.
  def test_an_argument_that_is_not_utf8_still_gets_the_refusal
    command = refusal('--directory', "#{@directory}/caf\xE9".b, locale: 'en_US.UTF-8')
    assert_equal ADD_ARGUMENTS, @advice
    assert_equal [@installer], Shellwords.split(command).drop(1)
  end

  # PowerShell runs the installer through `ruby`, cannot read POSIX escapes, and expands $ in
  # double quotes.
  def test_windows_gets_the_installer_path_in_single_quotes
    command = refusal('--status', platform: 'x64-mingw-ucrt')
    assert_equal ADD_ARGUMENTS, @advice
    assert_equal "/path/to/ruby-3.4/bin/ruby '#{@installer}'", command
  end

  # Git Bash and PowerShell escape an apostrophe differently, so no quoting suits both.
  def test_a_windows_path_with_an_apostrophe_is_named_in_prose
    prepare(@installer)
    # PowerShell also ends a single-quoted string at a typographic apostrophe.
    checkout = File.join(@directory, "O’Brien's $team")
    File.symlink(File.join(@directory, 'source'), checkout)
    installer = File.join(checkout, 'bin', 'install')
    output, status = Open3.capture2e(environment(platform: 'x64-mingw-ucrt'), installer, '--status')
    refute_predicate status, :success?, output
    assert_includes output, "then run the installer at #{installer} with it and your original arguments."
  end

  # Collapsing `..` after a symlink would name a different file, so the resolved path is printed.
  def test_a_symlink_followed_by_dot_dot_prints_the_installer_it_reached
    prepare(@installer)
    File.symlink(File.join(@directory, 'source', 'skills'), File.join(@directory, 'alias'))
    output, status = Open3.capture2e(environment, File.join(@directory, 'alias', '..', 'bin', 'install'), '--status')
    refute_predicate status, :success?, output
    assert_includes output, "that Ruby's path: /path/to/ruby-3.4/bin/ruby #{File.realpath(@installer)} --status"
  end

  def test_the_gem_installer_prints_its_own_rerun
    executable = File.join(@directory, 'source', 'exe', 'shaka-install')
    command = refusal('--status', installer: executable)
    assert_equal [executable, '--status'], Shellwords.split(command).drop(1)
  end

  private

  # Runs an installer through its shebang on the old Ruby and returns the printed command.
  def refusal(*, installer: @installer, platform: nil, locale: nil)
    prepare(installer)
    output, status = Open3.capture2e(environment(platform:, locale:), installer, *)
    refute_predicate status, :success?, output
    assert_includes output, 'Shaka needs Ruby 3.4 or newer; this Ruby is 3.3.7.'
    assert_includes output, 'terminal sandbox'
    refute_includes output, 'SHAKA_RUBY'
    refute_includes output, 's3cret'
    @advice, command = output.strip.split(/(?<=that Ruby's path)([^:]*): /, 2).values_at(1, 2)
    assert_match PLACEHOLDER, command, output
    command
  end

  # A copied package whose skill sits beside its installers, as in a checkout.
  def prepare(installer)
    replace_fixture_with_full_skill
    FileUtils.mkdir_p(File.dirname(installer))
    FileUtils.cp(File.expand_path('../exe/shaka-install', __dir__), installer) unless installer == @installer
    File.chmod(0o755, installer)
  end

  def environment(platform: nil, locale: nil)
    path = "#{File.dirname(old_ruby(platform))}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}"
    { 'HOME' => @home, 'PATH' => path, 'LC_ALL' => locale }.compact
  end

  # A `ruby` that reports 3.3.7, and optionally another platform.
  def old_ruby(platform)
    shim = File.join(@directory, 'old_ruby_version.rb')
    platform_line = "Object.send(:remove_const, :RUBY_PLATFORM)\nRUBY_PLATFORM = '#{platform}'\n" if platform
    File.write(shim, "Object.send(:remove_const, :RUBY_VERSION)\nRUBY_VERSION = '3.3.7'\n#{platform_line}")
    path = File.join(@directory, 'old-ruby', 'ruby')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/sh\nexec #{Shellwords.escape(RbConfig.ruby)} -W0 -r #{Shellwords.escape(shim)} \"$@\"\n")
    File.chmod(0o755, path)
    path
  end
end
