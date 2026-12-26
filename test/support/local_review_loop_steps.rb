# frozen_string_literal: true

require 'json'
require 'open3'
require 'tempfile'
require 'tmpdir'

# Drives rounds of a review loop against one ledger outside the checkout.
module LocalReviewLoopSteps
  private

  def in_loop
    with_repository do |root, base, head, bin|
      Dir.mktmpdir('shaka-ledger') do |directory|
        @root = root
        @base = base
        @bin = bin
        @ledger = File.join(directory, 'ledger.json')
        @trace = File.join(directory, 'loop-trace')
        yield head
      end
    end
  end

  def loop_round(head, findings:, **)
    write_executable(@bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      File.write(#{@trace.inspect}, STDIN.read)
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "x\\nREVIEWED #{head} BY openai/codex EFFORT UNKNOWN FINDINGS #{findings}\\n")
    RUBY
    output, error, status = run_review(@root, @base, head, @bin, ledger: @ledger, **)
    (@results ||= []) << assert_successful_review(output, error, status, head, 'codex')
    @results.last
  end

  def assert_refused(head, message, **)
    output, _error, status = run_review(@root, @base, head, @bin, ledger: @ledger, **)
    refute_predicate status, :success?
    assert_includes JSON.parse(output).fetch('reason'), message
  end

  # The requested model is kept apart from `model`, which only native usage may set.
  def assert_ledger_rounds(heads)
    rounds = JSON.parse(File.read(@ledger)).fetch('rounds')
    assert_equal(heads, rounds.map { |round| round.fetch('head') })
    refute(rounds.any? { |round| round.key?('model') })
  end

  def cap_settings_sha(settings = "review:\n  local_max_rounds: 1\n")
    path = File.join(@root, '.agents/shaka/config.yml')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, settings)
    git!(@root, 'add', '.')
    git!(@root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
         'commit', '--quiet', '-m', 'Set trusted round cap')
    git!(@root, 'rev-parse', 'HEAD').strip
  end

  def fix_commit(content = 'fixed')
    commit!(@root, content, 'Return the right exit code')
    git!(@root, 'rev-parse', 'HEAD').strip
  end

  # A count that disagrees with the report is refused before the real record lands.
  def record_fix(fix)
    record([], expect: false)
    record([{ 'id' => 'F1', 'summary' => 'Wrong exit code', 'class' => 'defect',
              'disposition' => 'fixed', 'commit' => fix, 'note' => 'private reasoning' }])
  end

  def record(findings, expect: true)
    Tempfile.create(['record-', '.json']) do |file|
      file.write(JSON.generate('findings' => findings, 'tokens' => '1,000'))
      file.close
      arguments = ['review', 'record', '--ledger', @ledger, '--content-file', file.path]
      _out, error, status = Open3.capture3(*self.class::COMMAND, *arguments)
      assert_equal expect, status.success?, error
    end
  end

  # Returns the prompt the Claude reviewer received.
  def claude_round(head)
    trace = File.join(File.dirname(@ledger), 'claude-trace')
    fake_claude(@bin, head)
    output, error, status = run_review(@root, @base, head, @bin, ledger: @ledger, reviewer: 'claude',
                                                                 env: { 'REVIEW_TRACE' => trace })
    @results << assert_successful_review(output, error, status, head, 'claude')
    JSON.parse(File.read(trace)).fetch('prompt')
  end

  # Codex reported one finding and Claude none; one record triages both rounds.
  def assert_one_triage
    assert_includes record_batch(self.class::NIT_FINDING)[1], 'must map each reviewer'
    output, error, status = record_batch(self.class::NIT_FINDING.merge('reviewers' => { 'openai/codex' => '1' }))
    assert_predicate status, :success?, error
    assert_equal [1, 2], JSON.parse(output).fetch('rounds')
  end

  def record_batch(finding)
    Tempfile.create(['record-', '.json']) do |file|
      file.write(JSON.generate('findings' => [finding]))
      file.close
      Open3.capture3(*self.class::COMMAND, 'review', 'record', '--ledger', @ledger, '--content-file', file.path)
    end
  end

  def assert_prior_round_prompt(prompt, fix)
    assert_match(/BEGIN PRIOR ROUND DATA [0-9a-f]{32}/, prompt)
    assert_includes prompt, "- [F1] defect: Wrong exit code (fixed in #{fix[0, 7]})"
    assert_includes prompt, "#{fix[0, 7]} Return the right exit code"
    refute_includes prompt, 'private reasoning'
  end
end
