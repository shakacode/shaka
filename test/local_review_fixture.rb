# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/git_template_fixture'
require 'shaka/local_review/evidence'

module LocalReviewArguments
  private

  # The base stands in for the trusted commit unless a test names one, or nil to leave it out.
  def review_arguments(root, base, head, reviewer, options)
    options = { criteria_ref: base }.merge(options) unless options[:settings_ref]
    arguments = [*self.class::COMMAND, 'review', 'run', '--root', root, '--base', base, '--head', head,
                 '--reviewer', reviewer]
    append_review_options(arguments, reviewer, options)
  end

  def append_review_options(arguments, reviewer, options)
    default_effort = reviewer.downcase == 'codex' ? nil : 'medium'
    arguments.push('--effort', options.fetch(:effort, default_effort)) if options.fetch(:effort, default_effort)
    %w[model criteria-ref settings-ref repository description-file timeout-seconds ledger
       max-review-executions budget-reason restart-after since-restart].each do |key|
      value = options[key.tr('-', '_').to_sym]
      arguments.push("--#{key}", value.to_s) if value
    end
    arguments
  end
end

module LocalReviewClaudeFixtureHelper
  private

  def fake_claude(bin, head, **options)
    write_executable(bin, 'claude', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ args: ARGV, prompt: STDIN.read, env: ENV.slice('CLAUDE_CODE_REMOTE_SESSION_ID') })) if ENV['REVIEW_TRACE']
      puts JSON.generate({ is_error: false, result: "#{options.fetch(:findings, 'no findings')}\\nREVIEWED #{head} BY anthropic/claude EFFORT #{options.fetch(:effort, 'medium')} FINDINGS 0",
                           model: #{options[:model].inspect},
                           modelUsage: #{options[:model_usage].inspect} })
    RUBY
  end
end

module LocalReviewFixture
  include LocalReviewArguments
  include LocalReviewClaudeFixtureHelper

  # Candidate-owned files tests place in the checkout; ignoring them keeps it clean, as review requires.
  CANDIDATE_FIXTURES = %w[/bin/ /codex /git /node /project-tool /project_ruby_options.rb /pr-description.txt
                          /ruby-path-trace.txt].freeze

  private

  def fake_codex(bin, head, effort: 'UNKNOWN')
    write_executable(bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      abort 'wrong executable name' if ENV['REVIEW_EXPECT_NAME'] && File.basename($PROGRAM_NAME) != ENV['REVIEW_EXPECT_NAME']
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ args: ARGV, prompt: STDIN.read, cwd: Dir.pwd }))
      report = ARGV.fetch(ARGV.index('-o') + 1)
      isolated = ARGV.each_cons(2).include?(['-c', 'skills.include_instructions=false'])
      review = isolated ? "no findings\\nREVIEWED #{head} BY openai/codex EFFORT #{effort} FINDINGS 0\\n" : 'Done / In progress / Blocked / Next'
      File.write(report, review)
    RUBY
  end

  def fake_unattested_codex(bin)
    write_executable(bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      report = ARGV.fetch(ARGV.index('-o') + 1)
      File.write(report, 'no attestation')
    RUBY
  end

  def fake_grok(bin, head)
    write_executable(bin, 'grok', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      prompt = ARGV.fetch(ARGV.index('--prompt-file') + 1)
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ args: ARGV, prompt: File.read(prompt), path: prompt }))
      puts "no findings\\nREVIEWED #{head} BY xai/grok EFFORT medium FINDINGS 0"
    RUBY
  end

  def assert_completed(output, head, reviewer)
    result = JSON.parse(output)
    assert_equal 'completed', result.fetch('status')
    assert_equal head, result.fetch('head')
    assert_match(/unchanged source|inspection coverage/, result.fetch('coverage'))
    assert_reviewed_by(result, head, reviewer)
    result
  end

  # The result records the reviewer's fields and its report closes with that reviewer's line.
  def assert_reviewed_by(result, head, reviewer)
    assert_equal Shaka::ReviewAttestation.parse(reviewer).to_h, result.fetch('reviewer')
    assert File.file?(result.fetch('report'))
    assert Shaka::LocalReviewEvidence.valid?(File.read(result.fetch('report')), head:, reviewer:)
  end

  def assert_successful_review(output, error, status, head, reviewer)
    assert_predicate status, :success?, error
    assert_completed(output, head, reviewer)
  end

  def assert_host_report(result)
    assert_equal 'reported', result.fetch('status')
    assert_equal 'host_report', result.fetch('evidence')
    refute result.fetch('cli_invocation_verified')
  end

  def cleanup_artifacts(result)
    return unless result

    %w[report usage diagnostic_path].each do |key|
      path = result[key]
      File.unlink(path) if path && File.file?(path)
    end
  end

  def run_review(root, base, head, bin, options = {})
    reviewer = options.fetch(:reviewer, 'codex')
    arguments = review_arguments(root, base, head, reviewer, options)
    # Keep the developer’s reviewer list and Codex home out of the fixture unless the test supplies its own.
    env = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => bin, 'CODEX_HOME' => nil }.merge(options.fetch(:env, {}))
    Open3.capture3(env, *arguments, chdir: options.fetch(:cwd, Dir.pwd))
  end

  def with_repository
    template = GitTemplateFixture.fetch(:local_review) { |dir| build_review_template(dir) }
    base, head = File.readlines(File.join(template, 'revisions'), chomp: true)
    Dir.mktmpdir('shaka-local-review') do |dir|
      root = GitTemplateFixture.copy(File.join(template, 'repo'), File.join(dir, 'repo'))
      Dir.mktmpdir('shaka-review-cli') { |bin| yield root, base, head, bin }
    end
  end

  def build_review_template(dir)
    root = File.join(dir, 'repo')
    Dir.mkdir(root)
    git!(root, 'init')
    File.write(File.join(root, '.git', 'info', 'exclude'), CANDIDATE_FIXTURES.join("\n"))
    File.write(File.join(root, 'AGENTS.md'), "Trusted test criteria\n")
    commit!(root, 'before', 'base')
    commit!(root, 'after', 'change')
    File.write(File.join(dir, 'revisions'), git!(root, 'rev-parse', 'HEAD^', 'HEAD'))
  end

  def commit!(root, contents, message)
    File.write(File.join(root, 'example.txt'), "#{contents}\n")
    git!(root, 'add', '.')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', message)
  end

  def write_executable(bin, name, script)
    path = File.join(bin, name)
    File.write(path, script)
    File.chmod(0o755, path)
  end

  def git!(root, *)
    output, status = Open3.capture2e(TEST_GIT, '-C', root, *)
    raise output unless status.success?

    output
  end
end
