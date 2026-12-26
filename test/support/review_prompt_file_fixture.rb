# frozen_string_literal: true

require_relative '../test_helper'
require 'fileutils'
require 'json'
require 'yaml'
require_relative '../repository_fixture'
require 'shaka/repository_config'
require 'shaka/trusted_config_source'
require 'shaka/seam/field_classifier'

# A repository's review instructions, read from the trusted commit and chosen per reviewer.
# Builds a repository whose trusted commit configures review prompts, and runs review run on it.
module ReviewPromptFileFixture
  COMMAND = SHAKA_COMMAND

  private

  def review_prompt(root, base, head, bin)
    output, error, status = run_review(root, base, head, bin)
    assert_predicate status, :success?, "#{output}\n#{error}"
    File.unlink(JSON.parse(output).fetch('report'))
    # The diff shows both versions of a changed prompt file as data; only the instructions matter here.
    JSON.parse(File.read(File.join(root, 'trace.json'))).fetch('prompt').split('SUPPORTING SOURCE DATA').first
  end

  # The run fills a model or effort from the machine reviewer list under HOME, so a real list would change it.
  def run_review(root, base, head, bin, *options)
    Dir.mktmpdir('shaka-home') do |home|
      Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'REVIEW_TRACE' => File.join(root, 'trace.json'),
                       'HOME' => home },
                     *COMMAND, 'review', 'run', '--root', root, '--base', base, '--head', head,
                     '--reviewer', 'codex', '--criteria-ref', base, *options)
    end
  end

  # Delegates to the real Git but stalls on the tree lookup that resolves a prompt file path.
  def stall_prompt_lookup(bin)
    write_executable(bin, 'git', <<~SH)
      #!/bin/sh
      case "$*" in *"ls-tree -z"*) sleep 6 ;; esac
      exec #{TEST_GIT} "$@"
    SH
  end

  def with_repository(review = {}, commands: true)
    Dir.mktmpdir('shaka-review-prompt-file') do |root|
      Dir.mktmpdir('shaka-review-prompt-cli') do |bin|
        base = trusted_commit(root, review, commands)
        File.write(File.join(root, '.agents/review-prompt.md'), "Candidate instructions\n")
        commit!(root, 'candidate change')
        head = git!(root, 'rev-parse', 'HEAD').strip
        fake_codex(bin, head)
        yield root, base, head, bin
      end
    end
  end

  def trusted_commit(root, review, commands)
    git!(root, 'init')
    FileUtils.mkdir_p(File.join(root, '.agents/shaka/bin'))
    if commands
      %w[setup validate test].each do |name|
        write_executable(File.join(root, '.agents/shaka/bin'), name, "#!/bin/sh\n")
      end
    end
    write_trusted_files(root, review)
    commit!(root, 'trusted')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def write_trusted_files(root, review)
    File.write(File.join(root, '.agents/review-prompt.md'), "Trusted repository instructions\n")
    File.write(File.join(root, '.agents/codex-prompt.md'), "Codex-only instructions\n")
    File.write(File.join(root, '.agents/empty-prompt.md'), "\n")
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(seam(review)))
  end

  # A `checkpoint` entry is its own top-level section, beside the review overrides.
  def seam(review)
    { 'version' => 1, 'merge' => { 'preference' => 'ask' },
      'review' => { 'required' => 'none' }.merge(review.except('checkpoint')) }.merge(review.slice('checkpoint'))
  end

  def fake_codex(bin, head)
    write_executable(bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ prompt: STDIN.read }))
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "no findings\\nREVIEWED #{head} BY openai/codex EFFORT UNKNOWN FINDINGS 0\\n")
    RUBY
  end

  def write_executable(directory, name, script)
    path = File.join(directory, name)
    File.write(path, script)
    File.chmod(0o755, path)
  end

  def commit!(root, message)
    git!(root, 'add', '.')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', message)
  end

  def git!(root, *)
    output, status = Open3.capture2e(TEST_GIT, '-C', root, *)
    raise output unless status.success?

    output
  end
end
