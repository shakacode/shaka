# frozen_string_literal: true

require_relative 'copy_setup_support'

# Both doctor reports show whether a copied skill has finished setup.
class CopySetupDoctorTest < Minitest::Test
  include CopySetupSupport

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

  def test_full_doctor_reports_the_copy_setup
    output, = helper('doctor', '--root', @home)
    assert_includes output, 'Install state — copied skill, setup not finished'
    assert_includes output, '· copy, setup not finished ·'
    helper('setup')
    output, = helper('doctor', '--root', @home)
    assert_includes output, 'Install state — copied skill, set up'
    assert_includes output, '· copy ·'
  end

  # A directory left where the recorded Ruby was is no Ruby either.
  def test_a_directory_at_the_recorded_ruby_path_is_not_setup
    FileUtils.mkdir_p(gone = File.join(@home, 'gone'))
    File.write(File.join(@skill, '.shaka-ruby'), "#{gone}\n")
    output, = helper('doctor', '--root', @home, ruby: RbConfig.ruby)
    assert_includes output, 'Install state — copied skill, setup not finished'
    output, status = helper('workflow')
    refute_predicate status, :success?
    assert_includes output, "Shaka cannot run the Ruby its setup recorded (#{gone})"
  end

  # SHAKA_RUBY lets doctor start even though ordinary launches would stop at the missing Ruby.
  def test_doctor_reports_a_recorded_ruby_that_is_gone
    File.write(File.join(@skill, '.shaka-ruby'), "#{File.join(@home, 'gone')}\n")
    output, = helper('doctor', '--root', @home, ruby: RbConfig.ruby)
    assert_includes output, 'Install state — copied skill, setup not finished'
  end
end
