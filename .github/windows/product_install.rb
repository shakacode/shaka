# frozen_string_literal: true

require 'json'
require 'open3'
require 'securerandom'
require 'tmpdir'

# The Windows install scenarios: each installs this checkout's head into a fresh home whose own Git
# settings convert line endings, and requires the stored bytes and the saved identity of that exact revision.
module WindowsProductInstall
  INSTALLS = { 'bin/install installs and verifies the helper' => :install_and_verify,
               'documented Windows install of a cloned checkout' => :documented_install,
               'bin/install pins a release from a local tag' => :release_install }.freeze
  HELPER = 'skills/shaka/scripts/shaka'

  private

  # Installs this checkout's head, not upstream main, from a local branch the installer clones.
  # The branch name is new for each run, and only a branch this run created is deleted.
  def install
    head = git_output('rev-parse', 'HEAD')
    branch = "shaka-windows-candidate-#{SecureRandom.hex(6)}"
    git_output('branch', branch, 'HEAD')
    created = branch
    check_install(head, *Dir.mktmpdir('shaka-windows-install') { |home| install_home(home) { yield home, branch } })
  ensure
    delete_branch(created) if created
  end

  # The home's global config asks Git to convert line endings, as a user's own setting can, and the
  # log shows where Git read it. A launcher with a carriage return fails the scenario.
  def install_home(home)
    File.write(File.join(home, '.gitconfig'), "[core]\n\tautocrlf = true\n")
    origin, = Open3.capture2(git_environment.merge('HOME' => home, 'USERPROFILE' => home),
                             'git', 'config', '--show-origin', 'core.autocrlf')
    puts "  inherited core.autocrlf: #{origin.strip}"
    output, success, source = yield
    launcher = File.join(home, '.local/share/shaka/source', HELPER)
    stored = File.file?(launcher) && !File.binread(launcher).include?("\r")
    puts "  #{HELPER} keeps stored line endings: #{stored}"
    [output, success && stored, source]
  end

  # Cleanup reports a failed delete instead of hiding the install's own error.
  def delete_branch(branch)
    git_output('branch', '--delete', '--force', branch)
  rescue RuntimeError => e
    puts "  cleanup: #{e.message}"
  end

  # The installer prints the revision it verified, abbreviated to however many digits Git chooses.
  def verified?(output, head)
    output[/^Verified Shaka installation: .* \((\h{7,40})\)\r?$/, 1].then { |shown| shown && head.start_with?(shown) }
  end

  # The second run reads the record the first one saved, as a later --verify or --update does.
  def install_and_verify(home, branch)
    installed, installed_ok = run_installer(home, '--agent', 'codex', '--repository', root, '--branch', branch)
    checked, checked_ok = run_installer(home, '--verify')
    puts "  --verify #{checked_ok ? 'succeeded' : 'failed'}: #{excerpt(checked)}"
    [installed, installed_ok && checked_ok, saved_source(home)]
  end

  def check_install(head, output, success, source)
    puts "  #{success ? 'succeeded' : 'failed'}: #{excerpt(output)}"
    puts "  saved identity: #{source.inspect}"
    raise "bin/install did not verify candidate #{head}" unless success && verified?(output, head)
    return if source == { 'kind' => 'revision', 'revision' => head }

    raise "bin/install did not save the exact revision #{head}"
  end

  # The manual installation guide's Windows recipe: clone with stored line endings, then install that
  # checkout itself.
  # The clone runs under the fresh home, so that home's core.autocrlf=true, not the runner's global
  # core.autocrlf=false, decides line endings unless the documented options do; the clone's own
  # installer then runs.
  def documented_install(home, branch)
    directory = File.join(home, '.local/share/shaka/source')
    cloned = system(git_environment.merge('HOME' => home, 'USERPROFILE' => home), 'git', 'clone', '--quiet',
                    '--config', 'core.autocrlf=false', '--config', 'core.eol=lf', '--branch', branch, root, directory)
    raise 'git clone failed' unless cloned

    output, success = run_installer(home, '--directory', directory, '--repository', root, '--branch', branch,
                                    '--agent', 'codex', installer: File.join(directory, 'bin/install'))
    [output, success, saved_source(home)]
  end

  # A release install clones the tag vVERSION. The tag exists only in a bare copy inside the fresh
  # home, which is deleted with it, so nothing is tagged in this checkout or pushed anywhere.
  def release_install(home, branch)
    repository = File.join(home, 'release.git')
    git_output('clone', '--quiet', '--bare', '--branch', branch, root, repository)
    version = File.read(File.join(root, 'skills/shaka/lib/shaka/version.rb'))[/VERSION = '([^']+)'/, 1]
    git_output('-C', repository, 'tag', "v#{version}", branch)
    output, success = run_installer(home, '--agent', 'codex', '--repository', repository, '--release', version)
    detached = success && git_output('-C', File.join(home, '.local/share/shaka/source'), 'branch',
                                     '--show-current').empty?
    puts "  release #{version} checkout is detached: #{detached}"
    [output, detached, saved_source(home)]
  end

  # The record's source identity says whether the install counted as the exact revision.
  def saved_source(home)
    record = File.join(home, '.local/share/shaka/source/.git/shaka-install.json')
    File.file?(record) ? JSON.parse(File.read(record)).dig('identity', 'source')&.slice('kind', 'revision') : nil
  end

  # Bounded, so a hung install fails the record instead of holding the job.
  def run_installer(home, *arguments, installer: File.join(root, 'bin/install'))
    environment = native_path.merge('HOME' => home, 'USERPROFILE' => home)
    output, error, success = capture([environment, RbConfig.ruby, installer, *arguments], 600)
    ["#{output}#{error}", success]
  end
end
