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
end
