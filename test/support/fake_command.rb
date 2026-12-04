# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Fake commands that a spawned helper finds on PATH ahead of the real ones. On Windows, Shaka
# looks a command up only as NAME.exe and never starts an extensionless file or a .cmd shim, so
# there each fake also gets NAME.exe: the launcher in fake_command.cs, which runs the Ruby fake.
module FakeCommand
  SOURCE = File.expand_path('fake_command.cs', __dir__)

  module_function

  def write(dir, name, source)
    path = File.join(dir, name)
    File.binwrite(path, "#!#{RbConfig.ruby}\n#{source}")
    File.chmod(0o755, path)
    FileUtils.cp(launcher, "#{path}.exe") if windows?
    path
  end

  # PATH with DIRS ahead of the current entries.
  def path(*dirs) = [*dirs, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)

  def windows? = RUBY_PLATFORM.match?(/mswin|mingw/)

  # Each test file runs in its own process, several at once, so the compiled launcher is cached
  # under the source's digest and renamed into place; a copy another process placed first is kept.
  def launcher
    @launcher ||= begin
      cached = File.join(Dir.tmpdir, "shaka-fake-command-#{Digest::SHA256.file(SOURCE).hexdigest[0, 16]}.exe")
      compile(cached) unless File.file?(cached)
      cached
    end
  end

  def compile(cached)
    staging = "#{cached}.#{Process.pid}.tmp"
    # csc reads a / inside a path as the start of an option, so it gets backslashes.
    output, status = Open3.capture2e(compiler, '/nologo', '/target:exe', "/out:#{windows_path(staging)}",
                                     windows_path(SOURCE))
    raise "Could not compile the fake command launcher:\n#{output}" unless status.success?

    File.rename(staging, cached)
  rescue SystemCallError
    raise unless File.file?(cached)
  ensure
    FileUtils.rm_f(staging) if staging
  end

  def windows_path(path) = path.tr('/', '\\')

  # The C# compiler that ships with .NET Framework 4 on every supported Windows.
  def compiler
    windows = ENV.fetch('WINDIR', 'C:/Windows').tr('\\', '/')
    found = Dir.glob(File.join(windows, 'Microsoft.NET/Framework*/v4*/csc.exe')).max
    found || raise('The fake command launcher needs csc.exe from .NET Framework 4, which was not found.')
  end
end
