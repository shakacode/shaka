# frozen_string_literal: true

require 'json'
require 'open3'
require 'securerandom'
require_relative 'temp_dir'
require_relative '../../skills/shaka/lib/shaka/install/version'

# The Windows install scenarios: each installs this checkout's head into a fresh home whose own Git
# settings convert line endings, and requires the stored bytes and the saved identity of that exact revision.
module WindowsProductInstall
  INSTALL_SECTIONS = { 'install_and_verify' => 'bin/install installs and verifies the helper',
                       'documented_install' => 'documented Windows install of a cloned checkout',
                       'release_install' => 'bin/install pins a release from a local tag' }.freeze
  HELPER = 'skills/shaka/scripts/shaka'

  private

  # Installs this checkout's head, not upstream main, from a local branch the installer clones.
  # The branch name is new for each run, and only a branch this run created is deleted.
  def install
    head = git_output('rev-parse', 'HEAD')
    branch = "shaka-windows-candidate-#{SecureRandom.hex(6)}"
    git_output('branch', branch, 'HEAD')
    created = branch
    result = WindowsTempDir.with('shaka-windows-install') { |home| install_home(home, branch) { yield home, branch } }
    check_install(head, *result)
  ensure
    delete_branch(created) if created
  end

  # The home's global config asks Git to convert line endings, as a user's own setting can. Before the
  # scenario runs, Git must report reading true from that file, and a control checkout must
  # give the launcher a carriage return, so a launcher that keeps LF afterwards shows the override worked.
  def install_home(home, branch)
    File.write(File.join(home, '.gitconfig'), "[core]\n\tautocrlf = true\n")
    check_inherited(home, branch)
    output, success, source = yield
    launcher = File.join(home, '.local/share/shaka/source', HELPER)
    stored = File.file?(launcher) && !File.binread(launcher).include?("\r")
    puts "  installed #{HELPER} keeps stored line endings: #{stored}"
    [output, success && stored, source]
  end

  # Run from the home, outside every repository, with the installer's own environment, so no
  # checkout's local config can supply or override the setting.
  def check_inherited(home, branch)
    environment = home_environment(home)
    origin, status = Open3.capture2(environment, *%w[git config --show-origin -z core.autocrlf], chdir: home)
    raise 'Git did not read core.autocrlf=true from the fresh home' unless status.success? && from_home?(origin, home)

    check_control_checkout(environment, home, branch)
  end

  def check_control_checkout(environment, home, branch)
    control = File.join(home, 'control')
    # Only the launcher is inspected. Copy objects so parallel Windows installs do not share
    # packfile hardlinks with root; leave the actual installer clones complete.
    system(environment, *%w[git clone -q -n --no-hardlinks -b], branch, root, control, chdir: home, exception: true)
    # Populate the index first so checkout honors committed .gitattributes.
    system(environment, 'git', 'read-tree', 'HEAD', chdir: control, exception: true)
    system(environment, 'git', 'checkout-index', '--', HELPER, chdir: control, exception: true)
    raise 'control checkout kept LF' unless File.binread(File.join(control, HELPER)).include?("\r")
  end

  # Git's NUL-separated output leaves the path unquoted. Compares files rather than spellings, since
  # Git may print a short or differently cased path.
  def from_home?(origin, home)
    path, value = origin.dup.force_encoding(Encoding::UTF_8).match(/\Afile:([^\0]+)\0([^\0]*)\0\z/)&.captures
    value == 'true' && File.identical?(path.to_s, File.join(home, '.gitconfig'))
  end

  # The fresh home's Git settings, with none of the runner's GIT_* variables pointing elsewhere,
  # and the PATH a PowerShell user's installer gets.
  def home_environment(home) = git_environment.merge(native_path).merge('HOME' => home, 'USERPROFILE' => home)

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
    cloned = system(home_environment(home), 'git', 'clone', '--quiet',
                    '--config', 'core.autocrlf=false', '--config', 'core.eol=lf', '--branch', branch, root, directory)
    raise 'git clone failed' unless cloned

    output, success = run_installer(home, '--directory', directory, '--repository', root, '--branch', branch,
                                    '--agent', 'codex', installer: File.join(directory, 'bin/install'))
    [output, success, saved_source(home)]
  end

  def release_install(home, branch)
    repository, version = release_fixture(home, branch)
    output, success = run_installer(home, '--agent', 'codex', '--repository', repository, '--release', version)
    detached = success && git_output('-C', File.join(home, '.local/share/shaka/source'), 'branch',
                                     '--show-current').empty?
    puts "  release #{version} checkout is detached: #{detached}"
    [output, detached, saved_source(home)]
  end

  # The release tag vVERSION exists only in a bare copy inside the fresh home, made without this
  # checkout's tags and deleted with the home, so nothing is tagged in this checkout or pushed
  # anywhere, and a published tag of the same version cannot collide with it. The tag is annotated,
  # as a published one is. The default branch then moves to a new commit after it, which needs no
  # earlier history, so installing the branch instead of the tag fails identity.
  def release_fixture(home, branch)
    repository = File.join(home, 'release.git')
    git_output(*%w[clone -q --bare --single-branch --no-tags --no-hardlinks -b], branch, root, repository)
    version = Shaka::Install::Version.read(File.join(root, 'skills/shaka/lib/shaka/version.rb'))
    fixture = ['-C', repository, '-c', 'user.name=Shaka Windows CI', '-c', 'user.email=ci@example.invalid',
               '-c', 'tag.gpgSign=false', '-c', 'commit.gpgSign=false']
    git_output(*fixture, 'tag', '-a', "v#{version}", '-m', "Fixture release #{version}", branch)
    later = git_output(*fixture, 'commit-tree', "#{branch}^{tree}", '-p', branch, '-m', 'Later fixture commit')
    git_output('-C', repository, 'update-ref', "refs/heads/#{branch}", later)
    [repository, version]
  end

  # The record's source identity says whether the install counted as the exact revision.
  def saved_source(home)
    record = File.join(home, '.local/share/shaka/source/.git/shaka-install.json')
    File.file?(record) ? JSON.parse(File.read(record)).dig('identity', 'source')&.slice('kind', 'revision') : nil
  end

  # Bounded, so a hung install fails the record instead of holding the job.
  def run_installer(home, *arguments, installer: File.join(root, 'bin/install'))
    environment = home_environment(home)
    output, error, success = capture([environment, RbConfig.ruby, installer, *arguments], 600)
    ["#{output}#{error}", success]
  end
end
