# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'shaka/executable_file'

# Team setup where Git ignores file modes. Git on Windows creates every repository that way, so these
# tests keep its own setting there and turn core.fileMode off elsewhere.
module SeamInitFileModeHelpers
  WRAPPERS = %w[.agents/shaka/bin/setup .agents/shaka/bin/test .agents/shaka/bin/validate].freeze
  GENERATED = ['.agents/shaka.md', '.agents/shaka/config.yml', *WRAPPERS].freeze

  def with_repository
    Dir.mktmpdir('shaka-seam-mode') do |root|
      FileUtils.mkdir_p(File.join(root, 'bin'))
      File.write(File.join(root, 'bin/check'), "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, File.join(root, 'bin/check'))
      git(root, 'init', '-q', '--initial-branch', 'main')
      git(root, 'config', 'core.fileMode', 'false') unless Shaka::ExecutableFile.windows?
      yield File.realpath(root)
    end
  end

  def commands
    ['--setup-command', 'bin/check', '--validate-command', 'bin/check', '--test-command', 'bin/check',
     '--review-policy', 'none']
  end

  def init!(root)
    _output, error, status = shaka('seam', 'init', '--root', root, *commands)
    assert_predicate status, :success?, error
    error
  end

  def shaka(*) = Open3.capture3(*SHAKA_COMMAND, *)

  def commit_all(root)
    git(root, 'add', '-A')
    git(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'setup')
  end

  def index_modes(root)
    git(root, 'ls-files', '--stage', '--', '.agents').lines(chomp: true).to_h do |line|
      entry, path = line.split("\t", 2)
      [path, entry.split.first]
    end
  end

  def git(root, *)
    output, error, status = Open3.capture3('git', '-C', root, *, binmode: true)
    raise error unless status.success?

    output
  end

  def commit_without_execute_bit(root)
    git(root, 'add', '--chmod=-x', '--', *WRAPPERS)
    commit_all(root)
  end

  def check_commit(root) = shaka('seam', 'check', '--root', root, '--ref', 'HEAD')
end

class SeamInitFileModeTest < Minitest::Test
  include SeamInitFileModeHelpers

  def test_settings_committed_after_init_are_accepted_from_the_commit
    with_repository do |root|
      init!(root)
      commit_all(root)

      output, error, status = check_commit(root)

      assert_predicate status, :success?, error
      assert_equal 'trusted/ref', JSON.parse(output).dig('validation', 'mode')
    end
  end

  def test_init_says_which_files_it_staged_and_stages_no_others
    with_repository do |root|
      error = init!(root)

      assert_equal WRAPPERS.to_h { [it, '100755'] }, index_modes(root)
      WRAPPERS.each { |path| assert_includes error, path }
      assert_includes error, 'staged'
    end
  end

  def test_repeat_init_accepts_its_own_files_and_stages_nothing_more
    with_repository do |root|
      init!(root)
      commit_all(root)

      assert_empty init!(root)
      assert_empty git(root, 'status', '--porcelain', '--', '.agents')
    end
  end

  def test_repeat_init_repairs_scripts_committed_without_the_execute_bit
    with_repository do |root|
      init!(root)
      commit_without_execute_bit(root)

      refute_empty init!(root)
      assert_equal(WRAPPERS, index_modes(root).select { |_path, mode| mode == '100755' }.keys)
    end
  end

  def test_the_refusal_names_a_command_that_fixes_every_script
    with_repository do |root|
      init!(root)
      commit_without_execute_bit(root)
      _output, error, = check_commit(root)

      git(root, *error[/`git (add [^`]+)`/, 1].split)
      commit_all(root)

      _output, error, status = check_commit(root)
      assert_predicate status, :success?, error
    end
  end

  # A carriage return in the first line would stop the script on macOS and Linux.
  def test_generated_files_keep_unix_line_endings
    with_repository do |root|
      init!(root)
      commit_all(root)

      GENERATED.each do |path|
        refute_includes File.binread(File.join(root, path)), "\r", path
        refute_includes git(root, 'cat-file', '-p', "HEAD:#{path}"), "\r", path
      end
    end
  end

  def test_init_reports_scripts_git_refuses_to_stage
    with_repository do |root|
      File.write(File.join(root, '.gitignore'), ".agents/\n")

      error = init!(root)

      assert_empty index_modes(root)
      assert_includes error, 'could not stage'
      assert_includes error, 'git add --chmod=+x'
    end
  end

  def test_init_leaves_the_index_alone_when_git_records_modes
    skip 'Git on Windows ignores file modes' if Shaka::ExecutableFile.windows?

    with_repository do |root|
      git(root, 'config', 'core.fileMode', 'true')

      assert_empty init!(root)
      assert_empty index_modes(root)
    end
  end

  def test_private_setup_stages_nothing
    with_repository do |root|
      commit_all(root)
      sha = git(root, 'rev-parse', 'HEAD').strip

      _output, error, status = shaka('seam', 'private', 'setup', '--root', root, '--ref', sha, *commands,
                                     '--no-personal-file')

      assert_predicate status, :success?, error unless Shaka::ExecutableFile.windows?
      assert_empty index_modes(root)
    end
  end
end
