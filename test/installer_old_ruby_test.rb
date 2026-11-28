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
    replace_fixture_with_full_skill
    File.chmod(0o755, @installer)
    # The space shows the printed command quotes each argument.
    output, status = Open3.capture2e(environment, @installer, '--status', '--directory',
                                     File.join(@directory, 'my project'))
    refute_predicate status, :success?, output
    assert_includes output, 'Shaka needs Ruby 3.4 or newer; this Ruby is 3.3.7.'
    refute_includes output, 'SHAKA_RUBY'

    output, status = Open3.capture2e(environment, 'sh', '-c', rerun(output))
    assert_predicate status, :success?, output
    assert_includes output, 'Shaka install state:'
  end

  private

  # The printed command with its placeholder replaced by this Ruby, while the old one stays first on PATH.
  def rerun(refusal)
    command = refusal.strip.split("that Ruby's path: ", 2).last
    assert_match PLACEHOLDER, command, refusal
    command.sub(PLACEHOLDER, "#{Shellwords.escape(RbConfig.ruby)} ")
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
