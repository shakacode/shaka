# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Copies the skill into a temporary HOME the way `npx skills add` does, and runs the copy's own
# launcher in a child process.
module CopySetupSupport
  SOURCE = File.expand_path('../skills/shaka', __dir__)

  def setup
    skip('Windows cannot start the sh launcher directly') if RbConfig::CONFIG['host_os'].match?(/mswin|mingw/)
    # macOS reaches the temporary directory through /var, which links to /private/var.
    @home = File.realpath(Dir.mktmpdir('shaka-copy-home'))
    @skill = File.join(@home, '.agents', 'skills', 'shaka')
    FileUtils.mkdir_p(File.dirname(@skill))
    FileUtils.cp_r(SOURCE, @skill)
  end

  def teardown = (FileUtils.remove_entry(@home) if @home)

  private

  def assert_refused
    output, status = helper('setup')
    refute_predicate status, :success?
    assert_includes output, 'was not copied by a skills tool'
    refute_path_exists File.join(@skill, '.shaka-ruby')
  end

  def helper(*, path: nil, helper: File.join(@skill, 'scripts', 'shaka'), directory: @home, ruby: nil)
    search = [path, File.dirname(RbConfig.ruby), '/usr/bin', '/bin'].compact.join(File::PATH_SEPARATOR)
    environment = { 'HOME' => @home, 'PATH' => search, 'SHAKA_RUBY' => ruby, 'RUBYOPT' => nil }
    Open3.capture2e(environment, helper, *, chdir: directory)
  end

  def json(result)
    output, status = result
    assert_predicate status, :success?, output
    JSON.parse(output.lines.last)
  end

  # The project's Ruby is first on PATH and refuses to run.
  def project_ruby
    bin = File.join(@home, 'project-bin')
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, 'ruby'), "#!/bin/sh\necho 'project ruby ran' >&2\nexit 1\n")
    File.chmod(0o755, File.join(bin, 'ruby'))
    bin
  end
end
