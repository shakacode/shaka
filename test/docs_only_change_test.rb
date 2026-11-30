# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../.github/windows/session'
require 'fileutils'
require 'shellwords'

class DocsOnlyChangeTestSupport < Minitest::Test
  SCRIPT = File.expand_path('../bin/docs-only-change', __dir__)
  REAL_GIT = TEST_GIT
  FAKE_RAN = '.git/fake-git-ran'

  def setup
    @root = Dir.mktmpdir('docs-only-change')
    initialize_repository
    @main = git('branch', '--show-current').strip
    @base = git('rev-parse', 'HEAD').strip
  end

  def initialize_repository
    git('init', '-q')
    git('config', 'user.email', 'test@example.com')
    git('config', 'user.name', 'Test User')
    write('README.md', "Hello\n")
    write('docs/guide.md', "Guide\n")
    write('lib/example.rb', "puts :example\n")
    git('add', '.')
    git('commit', '-qm', 'Initial')
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  private

  # A developer's BASH_ENV can put the real git ahead of a fake one on PATH.
  def classify(base = @base, environment = {})
    Open3.capture2e({ 'BASH_ENV' => nil }.merge(environment), *classifier_command, base, chdir: @root)
  end

  def classifier_command
    return [SCRIPT] unless WINDOWS

    bash = WindowsSession.new(@root).git_bash_candidates.find { |path| File.file?(path) } || 'bash'
    [bash, '--noprofile', '--norc', SCRIPT]
  end

  def commit_change(path, content, message)
    write(path, content)
    git('add', '.')
    git('commit', '-qm', message)
  end

  def commit_executable_document
    path = 'docs/guide.md'
    set_document_mode(path, executable: true)
    git('add', '--', path) unless WINDOWS
    git('commit', '-qm', 'Make documentation executable')
    git('rev-parse', 'HEAD').strip
  end

  def set_document_mode(path, executable:)
    # Git for Windows can store the executable bit in its index, even though the fixture's file mode cannot.
    if WINDOWS
      git('add', executable ? '--chmod=+x' : '--chmod=-x', '--', path)
    else
      FileUtils.chmod(executable ? 0o755 : 0o644, File.join(@root, path))
    end
  end

  def git(*)
    output, status = Open3.capture2e('git', *, chdir: @root)
    raise output unless status.success?

    output
  end

  def write(path, content)
    destination = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, content)
  end

  def fake_git_that_fails_diff
    directory = File.join(@root, '.git/fake-bin')
    ran = Shellwords.escape(File.join(@root, FAKE_RAN))
    real_git = Shellwords.escape(File.expand_path(REAL_GIT))
    FileUtils.mkdir_p(directory)
    File.binwrite(File.join(directory, 'git'),
                  "#!/bin/sh\n[ \"$1\" = diff ] && { : > #{ran}; exit 1; }\nexec #{real_git} \"$@\"\n")
    FileUtils.chmod(0o755, File.join(directory, 'git'))
    directory
  end
end

class DocsOnlyChangeTest < DocsOnlyChangeTestSupport
  def test_accepts_declarative_sidebar_data
    write('docs/sidebars.json', '{"docsSidebar":["guide"]}')
    output, status = classify
    assert_predicate status, :success?, output
  end

  def test_accepts_readme_and_docs_changes
    write('README.md', "Hello human\n")
    write('docs/guide.md', "Better guide\n")
    output, status = classify
    assert_predicate status, :success?, output
    assert_includes output, 'Documentation-only change'
  end

  def test_accepts_internal_markdown_at_any_depth
    write('internal/plan.md', "Plan\n")
    write('internal/adr/0001-choice.md', "Decision\n")
    output, status = classify
    assert_predicate status, :success?, output
  end

  # bin/run-tests --changed runs test/skill_test.rb, which names this guide, so it needs no exception.
  def test_accepts_the_maintenance_guide_the_tests_read
    write('internal/improving-shaka.md', "Guide\n")
    output, status = classify
    assert_predicate status, :success?, output
  end

  def test_rejects_non_markdown_under_internal
    write('internal/adr/diagram.svg', "<svg/>\n")
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_accepts_an_untracked_doc
    write('docs/new.md', "New\n")
    _output, status = classify
    assert_predicate status, :success?
  end

  def test_accepts_docs_branch_when_the_base_branch_has_newer_code
    git('checkout', '-qb', 'docs-branch')
    commit_change('docs/guide.md', "Better guide\n", 'Update docs')
    git('checkout', '-q', @main)
    commit_change('lib/example.rb', "puts :newer_main\n", 'Advance main')
    newer_base = git('rev-parse', 'HEAD').strip
    git('checkout', '-q', 'docs-branch')
    output, status = classify(newer_base)
    assert_predicate status, :success?, output
  end

  def test_rejects_mixed_changes
    write('docs/guide.md', "Better guide\n")
    write('lib/example.rb', "puts :changed\n")
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_rejects_staged_code_hidden_by_the_working_tree
    write('docs/guide.md', "Better guide\n")
    write('lib/example.rb', "puts :staged\n")
    git('add', 'lib/example.rb')
    write('lib/example.rb', "puts :example\n")

    _output, status = classify

    refute_predicate status, :success?
  end

  def test_rejects_instruction_markdown
    write('AGENTS.md', "Instructions\n")
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_rejects_non_markdown_files_under_docs
    write('docs/tool.rb', "puts :tool\n")
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_accepts_figures
    write('docs/img/figure.svg', "<svg/>\n")
    File.binwrite(File.join(@root, 'docs/img/photo.webp'), "RIFF\x00\x00\x00\x00WEBP".b)
    output, status = classify
    assert_predicate status, :success?, output
  end

  def test_rejects_an_executable_figure
    write('docs/img/figure.svg', "<svg/>\n")
    set_document_mode('docs/img/figure.svg', executable: true)
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_rejects_executable_markdown
    set_document_mode('docs/guide.md', executable: true)
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_rejects_an_untracked_broken_symlink
    File.symlink('missing.md', File.join(@root, 'docs/broken.md'))
    _output, status = classify
    refute_predicate status, :success?
  end
end

class DocsOnlyChangeBaseModeTest < DocsOnlyChangeTestSupport
  def test_rejects_an_incomplete_inventory
    write('docs/new.md', "New\n")
    environment = { 'PATH' => [fake_git_that_fails_diff, ENV.fetch('PATH')].join(File::PATH_SEPARATOR) }
    _output, status = classify(@base, environment)
    assert_path_exists File.join(@root, FAKE_RAN), 'The fake git never ran; check PATH inside the script.'
    refute_predicate status, :success?
  end

  def test_rejects_an_unmerged_document
    git('checkout', '-qb', 'other')
    commit_change('docs/guide.md', "Other\n", 'Other change')
    git('checkout', '-q', @main)
    commit_change('docs/guide.md', "Main\n", 'Main change')
    _output, merge = Open3.capture2e('git', 'merge', 'other', chdir: @root)

    refute_predicate merge, :success?
    _output, status = classify
    refute_predicate status, :success?
  end

  def test_rejects_normalizing_executable_markdown
    executable_base = commit_executable_document
    set_document_mode('docs/guide.md', executable: false)
    _output, status = classify(executable_base)
    refute_predicate status, :success?
  end

  def test_rejects_deleting_executable_markdown
    executable_base = commit_executable_document
    FileUtils.rm(File.join(@root, 'docs/guide.md'))
    _output, status = classify(executable_base)
    refute_predicate status, :success?
  end

  def test_rejects_a_rename_from_code_into_docs
    FileUtils.mv(File.join(@root, 'lib/example.rb'), File.join(@root, 'docs/example.rb'))

    _output, status = classify

    refute_predicate status, :success?
  end

  def test_rejects_empty_changes_and_unknown_bases
    _output, unchanged = classify
    _output, unknown = classify('missing-base')

    refute_predicate unchanged, :success?
    refute_predicate unknown, :success?
  end
end
