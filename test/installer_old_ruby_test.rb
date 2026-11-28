# frozen_string_literal: true

require_relative 'install_support'
require 'shellwords'

# bin/install starts through `env ruby`, so only a different Ruby gets past its refusal;
# SHAKA_RUBY, which only the helper's launcher reads, would not.
class InstallerOldRubyTest < Minitest::Test
  include InstallTestSupport

  PLACEHOLDER = %r{\A/path/to/ruby-3\.4/bin/ruby }

  # Windows CreateProcess cannot start a script through its shebang.
  def setup = WINDOWS ? skip('Windows cannot start bin/install through its shebang') : super
  def teardown = (super if @directory)

  def test_following_the_printed_command_with_ruby_3_4_reaches_the_installer
    # The space shows the printed command quotes each argument.
    arguments = ['--status', '--directory', File.join(@directory, 'my project')]
    command = refusal(*arguments)
    assert_equal [@installer, *arguments], Shellwords.split(command).drop(1)
    assert_empty @advice

    output, status = Open3.capture2e(environment, 'sh', '-c',
                                     command.sub(PLACEHOLDER, "#{Shellwords.escape(RbConfig.ruby)} "))
    assert_predicate status, :success?, output
    assert_includes output, 'Shaka install state:'
  end

  # Refusals are pasted into PRs, as Install::Refusal.url explains.
  # The installer accepts abbreviated options, so every spelling is masked; a path that
  # contains a URL stays exact.
  def test_the_printed_command_hides_repository_credentials
    directory = File.join(@directory, 'https://team@host', 'project')
    command = refusal('--repository', 'https://person:s3cret@example.com/a.git',
                      '--repo=https://person:s3cret@example.com/b.git', '--directory', directory)
    refute_includes command, 's3cret'
    assert_equal ' and CREDENTIALS with the repository credentials', @advice
    assert_equal [@installer, '--repository', 'https://CREDENTIALS@example.com/a.git',
                  '--repo=https://CREDENTIALS@example.com/b.git', '--directory', directory],
                 Shellwords.split(command).drop(1)
  end

  def test_the_gem_installer_prints_its_own_rerun
    executable = File.join(@directory, 'source', 'exe', 'shaka-install')
    command = refusal('--status', installer: executable)
    assert_equal [executable, '--status'], Shellwords.split(command).drop(1)
  end

  private

  # Runs an installer through its shebang on the old Ruby and returns the printed command.
  def refusal(*, installer: @installer)
    prepare(installer)
    output, status = Open3.capture2e(environment, installer, *)
    refute_predicate status, :success?, output
    assert_includes output, 'Shaka needs Ruby 3.4 or newer; this Ruby is 3.3.7.'
    refute_includes output, 'SHAKA_RUBY'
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

  def environment
    { 'HOME' => @home, 'PATH' => "#{File.dirname(old_ruby)}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}" }
  end

  # A `ruby` that reports 3.3.7.
  def old_ruby
    shim = File.join(@directory, 'old_ruby_version.rb')
    File.write(shim, "Object.send(:remove_const, :RUBY_VERSION)\nRUBY_VERSION = '3.3.7'\n")
    path = File.join(@directory, 'old-ruby', 'ruby')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/sh\nexec #{Shellwords.escape(RbConfig.ruby)} -W0 -r #{Shellwords.escape(shim)} \"$@\"\n")
    File.chmod(0o755, path)
    path
  end
end
