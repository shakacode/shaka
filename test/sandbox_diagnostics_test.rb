# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'

# Verifies terminal-sandbox guidance across doctor checks and RubyRequirement.
class SandboxDiagnosticsTest < Minitest::Test
  include DoctorHelper

  SOURCE_HELPER = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
  OLD_RUBY = 'Object.send(:remove_const, :RUBY_VERSION); RUBY_VERSION = "3.3.7"; load ARGV.shift'

  def test_doctor_surfaces_sandbox_guidance_when_gh_and_git_hit_eperm
    gh_error = 'failed to read configuration: open /Users/me/.config/gh/config.yml: operation not permitted'
    git_error = "fatal: unable to access '/Users/me/.gitconfig': Operation not permitted"
    report, blocked = doctor(responses: { version: ['', gh_error, false], view: ['', gh_error, false],
                                          git: ['', git_error, false] })
    assert blocked
    assert_includes report, 'terminal sandbox'
    assert_includes report, '~/.config/gh'
    assert_includes report, '~/.gitconfig'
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
end
