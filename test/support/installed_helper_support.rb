# frozen_string_literal: true

# Starts an installed Shaka helper binary; kept out of InstallTestSupport so install unit tests that
# never invoke `shaka` do not pull skills/shaka/scripts/shaka.rb into ChangedTests.
module InstalledHelperSupport
  def installed_helper = shaka_command(File.join(@destination, 'scripts', 'shaka'))

  def assert_installed_doctor_works_from_second_worktree
    second_worktree = File.join(@directory, 'worktree-b')
    FileUtils.mkdir_p(second_worktree)
    output, status = Open3.capture2e(*installed_helper, 'doctor',
                                     '--installation-json', chdir: second_worktree)
    assert_predicate status, :success?, output
    identity = JSON.parse(output)
    assert_equal 'development', identity.fetch('source').fetch('kind')
    assert_equal Shaka::VERSION, identity.fetch('version')
    report, = Open3.capture2e(*installed_helper, 'doctor', chdir: second_worktree)
    assert_includes report, "installation #{identity.fetch('version')} · development base UNKNOWN content"
  end
end
