# frozen_string_literal: true

require 'securerandom'
require 'tmpdir'

# Share a read-only candidate branch until every independent installer home has been removed.
module WindowsInstallScenarios
  INSTALLS = { 'bin/install installs and verifies the helper' => :install_and_verify,
               'documented Windows install of a cloned checkout' => :documented_install,
               'bin/install pins a release from a local tag' => :release_install }.freeze

  def installs
    with_candidate do |head, branch|
      workers = INSTALLS.transform_values do |scenario|
        Thread.new do
          Thread.current.report_on_exception = false
          install(head, branch, scenario)
        end
      end
      workers.each { |name, worker| record(name) { worker.value } }
    end
    self
  end

  private

  # Installs this checkout's head, not upstream main, from a local branch the installer clones.
  # The branch name is new for each run, and only a branch this run created is deleted.
  def with_candidate
    head = git_output('rev-parse', 'HEAD')
    branch = "shaka-windows-candidate-#{SecureRandom.hex(6)}"
    git_output('branch', branch, 'HEAD')
    created = branch
    yield head, branch
  ensure
    delete_branch(created) if created
  end

  def install(head, branch, scenario)
    result = Dir.mktmpdir('shaka-windows-install') do |home|
      install_home(home, branch) { send(scenario, home, branch) }
    end
    check_install(head, *result)
  end

  # Cleanup reports a failed delete instead of hiding the install's own error.
  def delete_branch(branch)
    git_output('branch', '--delete', '--force', branch)
  rescue RuntimeError => e
    puts "  cleanup: #{e.message}"
  end
end
