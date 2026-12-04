# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# A skill copied by `npx skills add` finishes setup on its first run: it records its Ruby, so a
# project's Ruby on PATH no longer decides whether Shaka starts. Every call runs the copy's own
# launcher in a child process with a temporary HOME.
class CopySetupTest < Minitest::Test
  SOURCE = File.expand_path('../skills/shaka', __dir__)

  def setup
    skip('Windows cannot start the sh launcher directly') if RbConfig::CONFIG['host_os'].match?(/mswin|mingw/)
    @home = Dir.mktmpdir('shaka-copy-home')
    @skill = File.join(@home, '.agents', 'skills', 'shaka')
    FileUtils.mkdir_p(File.dirname(@skill))
    FileUtils.cp_r(SOURCE, @skill)
  end

  def teardown = (FileUtils.remove_entry(@home) if @home)

  def test_update_check_asks_for_setup_until_it_runs
    before = json(helper('update-check'))
    assert_equal %w[uninstalled setup_needed], before.values_at('status', 'reason')
    assert_includes before.fetch('guidance'), "#{@skill}/scripts/shaka setup"

    assert_includes json(helper('setup')).fetch('guidance'), 'npx skills update shaka'
    assert_equal %w[custom copy], json(helper('update-check')).values_at('status', 'reason')
  end

  def test_set_up_copy_ignores_the_project_ruby_on_path
    output, status = helper('workflow', path: project_ruby)
    refute_predicate status, :success?, 'a copy without setup runs the first ruby on PATH'
    assert_includes output, 'project ruby ran'

    helper('setup')
    output, status = helper('workflow', path: project_ruby)
    assert_predicate status, :success?, output
    assert_includes output, '# Shaka workflow'
  end

  def test_setup_records_again_after_the_recorded_ruby_is_removed
    File.write(File.join(@skill, '.shaka-ruby'), "#{File.join(@home, 'gone')}\n")
    output, status = helper('workflow')
    refute_predicate status, :success?
    assert_includes output, "Put Ruby 3.4 first on PATH and run \"#{@skill}/scripts/shaka\" setup"

    assert_equal 'ready', json(helper('setup')).fetch('status')
    assert_equal "#{RbConfig.ruby}\n", File.read(File.join(@skill, '.shaka-ruby'))
  end

  def test_setup_works_through_a_linked_host_skill
    link = File.join(@home, '.claude', 'skills', 'shaka')
    FileUtils.mkdir_p(File.dirname(link))
    File.symlink(@skill, link)
    assert_equal 'ready', json(helper('setup', helper: File.join(link, 'scripts', 'shaka'))).fetch('status')
    assert_path_exists File.join(@skill, '.shaka-ruby')
  end

  # A project-scope `npx skills add` puts the copy inside the project the agent works in.
  def test_setup_refuses_a_copy_inside_the_checkout_being_worked_in
    FileUtils.mkdir_p(File.join(@home, '.git'))
    output, status = helper('setup')
    refute_predicate status, :success?
    assert_includes output, "inside #{File.realpath(@home)}, the Git checkout you are working in"
    refute_path_exists File.join(@skill, '.shaka-ruby')
  end

  # Many people keep ~/.agents or ~/.claude in a dotfiles repository.
  def test_setup_accepts_a_copy_in_another_git_repository
    FileUtils.mkdir_p([File.join(@home, '.agents', '.git'), project = File.join(@home, 'project')])
    assert_equal 'ready', json(helper('setup', directory: project)).fetch('status')
  end

  def test_setup_refuses_an_installer_package_and_a_shaka_source_checkout
    package = File.dirname(@skill, 2)
    # The launcher itself refuses an installed package that has no Ruby record.
    File.write(File.join(package, '.shaka-install.json'), '{}')
    refute_predicate helper('setup').last, :success?
    refute_path_exists File.join(@skill, '.shaka-ruby')
    File.unlink(File.join(package, '.shaka-install.json'))

    FileUtils.mkdir_p(File.join(package, 'bin'))
    File.write(File.join(package, 'bin', 'install'), "require_relative '../skills/shaka/lib/shaka/installer'\n")
    assert_refused
  end

  def test_doctor_asks_for_setup_then_reports_the_copy
    project = File.join(@home, 'project')
    FileUtils.mkdir_p(project)
    output, = helper('doctor', '--brief', '--root', project, directory: project)
    assert_includes output, "/.agents/skills/shaka is a copy whose setup is not finished\n    Next: This copy"

    helper('setup')
    output, = helper('doctor', '--brief', '--root', project, directory: project)
    assert_includes output, '[HEALTHY] Installation — '
    assert_includes output, 'a copy updated by the tool that installed it'
  end

  private

  def assert_refused
    output, status = helper('setup')
    refute_predicate status, :success?
    assert_includes output, 'was not copied by a skills tool'
    refute_path_exists File.join(@skill, '.shaka-ruby')
  end

  def helper(*, path: nil, helper: File.join(@skill, 'scripts', 'shaka'), directory: @home)
    search = [path, File.dirname(RbConfig.ruby), '/usr/bin', '/bin'].compact.join(File::PATH_SEPARATOR)
    environment = { 'HOME' => @home, 'PATH' => search, 'SHAKA_RUBY' => nil, 'RUBYOPT' => nil }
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
