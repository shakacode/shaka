# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

# Runs the hosted review workflow's own step that chooses between the full and the short review.
module ReviewDepthFixture
  ROOT = File.expand_path('../..', __dir__)
  WORKFLOW = File.join(ROOT, '.github/workflows/claude-code-review.yml')
  TEMPLATE = File.join(ROOT, 'skills/shaka/config/claude-code-review.yml')
  HEAD = 'a' * 40
  REPORT_URL = 'https://github.com/o/r/pull/1#issuecomment-1'
  SHAKA = { 'depth' => 'shaka', 'report' => REPORT_URL }.freeze
  FULL = { 'depth' => 'full', 'report' => '' }.freeze

  def setup
    super
    @directory = Dir.mktmpdir('review-depth')
    @output = File.join(@directory, 'output')
    @summary = File.join(@directory, 'summary.md')
    steps = YAML.load_file(WORKFLOW).dig('jobs', 'claude-review', 'steps')
    @script = steps.find { |step| step['id'] == 'depth' }.fetch('run')
  end

  def teardown
    super
    FileUtils.remove_entry(@directory)
  end

  private

  # A fake gh serves comments.json, then later.json from its second call on; nil makes it fail.
  def depth(comments, later: nil, wait: 0, head: HEAD)
    File.write(@output, '')
    install_github(comments, later)
    environment = { 'BASH_ENV' => nil, 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}",
                    'GITHUB_REPOSITORY' => 'o/r', 'GITHUB_OUTPUT' => @output, 'GITHUB_STEP_SUMMARY' => @summary,
                    'REVIEW_PR' => '1', 'REVIEW_HEAD' => head, 'PR_AUTHOR' => 'author',
                    'LOCAL_REVIEW_WAIT_SECONDS' => wait.to_s, 'LOCAL_REVIEW_POLL_SECONDS' => '0' }
    output, status = Open3.capture2e(environment, 'bash', '-c', @script)
    assert_predicate status, :success?, output
    File.readlines(@output, chomp: true).to_h { |line| line.split('=', 2) }
  end

  def install_github(comments, later)
    FileUtils.rm_f(File.join(@directory, 'called'))
    File.write(File.join(@directory, 'comments.json'), JSON.generate([comments]))
    File.write(File.join(@directory, 'later.json'), JSON.generate([later || comments]))
    serve = 'if [ -f called ]; then cat later.json; else touch called; cat comments.json; fi'
    serve = 'exit 1' if comments.nil?
    File.write(File.join(@directory, 'gh'), "#!/bin/sh\ncd '#{@directory}' && #{serve}\n")
    File.chmod(0o700, File.join(@directory, 'gh'))
  end
end
