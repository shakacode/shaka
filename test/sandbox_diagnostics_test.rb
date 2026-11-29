# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'

# Verifies terminal-sandbox guidance across doctor checks and RubyRequirement.
class SandboxDiagnosticsTest < Minitest::Test
  include DoctorHelper

  SOURCE_HELPER = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
  OLD_RUBY = 'Object.send(:remove_const, :RUBY_VERSION); RUBY_VERSION = "3.3.7"; load ARGV.shift'

  def test_doctor_surfaces_sandbox_guidance_when_gh_or_git_config_hits_eperm
    seen_chdir = nil
    report, blocked = doctor(runner: sandbox_runner { |chdir| seen_chdir = chdir })
    assert blocked
    assert_equal File.expand_path('..', __dir__), seen_chdir
    assert_includes report, 'git cannot read configuration'
    assert_includes report, '~/.config/gh'
    assert_includes report, '~/.gitconfig'
  end

  def test_repository_access_classifies_later_stderr_line_and_keeps_auth_guidance_for_ssh_permission_denied
    multiline = "error loading config\nopen /Users/me/.config/gh/config.yml: operation not permitted"
    report, = doctor(responses: { view: ['', multiline, false] })
    assert_includes report, 'Repository access — no writable GitHub repository resolved here: error loading config'
    assert_includes report, 'A terminal sandbox may be blocking GitHub CLI or ~/.config/gh'

    ssh_report, = doctor(responses: { view: ['', 'git@github.com: Permission denied (publickey).', false] })
    assert_includes ssh_report, 'sign in with `gh auth login`'
    refute_includes ssh_report, 'terminal sandbox'
  end

  def test_doctor_ruby_check_mentions_terminal_sandbox
    report, blocked = doctor(ruby_version: '3.3.9')
    assert blocked
    assert_includes report, 'terminal sandbox'
  end

  def test_old_ruby_requirement_mentions_terminal_sandbox
    output, status = Open3.capture2e(RbConfig.ruby, '-W0', '-e', OLD_RUBY, SOURCE_HELPER, '--help')
    refute_predicate status, :success?, output
    assert_includes output, 'terminal sandbox'
  end

  private

  def sandbox_runner
    gh_error = 'failed to read configuration: open /Users/me/.config/gh/config.yml: operation not permitted'
    git_error = "fatal: unable to access '/Users/me/.gitconfig-canonical': Operation not permitted"
    stub = stub_gh(version: ['', gh_error, false], view: ['', gh_error, false], git_config: ['', git_error, false])
    lambda do |argv, chdir = nil|
      yield chdir if argv == %w[git config --get user.name]
      stub.call(argv, chdir)
    end
  end
end
