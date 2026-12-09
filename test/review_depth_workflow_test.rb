# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'local_review_comment_test'
require 'json'
require 'yaml'

# Exercise the packaged depth script with one GitHub fixture.
class ReviewDepthWorkflowTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  include LocalReviewCommentFixture

  ROOT = File.expand_path('..', __dir__)
  TEMPLATE = File.join(ROOT, 'skills/shaka/config/claude-code-review.yml')
  HEAD = 'a' * 40
  REPORT_URL = 'https://github.com/o/r/pull/1#issuecomment-1'
  SHAKA = { 'depth' => 'shaka', 'report' => REPORT_URL }.freeze
  FULL = { 'depth' => 'full', 'report' => '' }.freeze

  def setup
    @directory = Dir.mktmpdir('review-depth')
    @output = File.join(@directory, 'output')
    @summary = File.join(@directory, 'summary.md')
    steps = YAML.load_file(TEMPLATE).dig('jobs', 'claude-review', 'steps')
    @script = steps.find { |step| step['id'] == 'depth' }.fetch('run')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_author_local_review_of_this_head_selects_the_shaka_pass
    assert_equal SHAKA, depth([local_review])
    assert_equal SHAKA, depth([local_review(key: 'local-adversarial-review')])
  end

  def test_other_heads_authors_and_hosted_reports_select_the_full_review
    [local_review(head: 'b' * 40),
     local_review(login: 'someone-else'),
     local_review(body: "REVIEWED #{HEAD} BY claude FINDINGS 0 PROVIDER anthropic"),
     local_review(key: 'walkthrough'),
     { 'user' => { 'login' => 'claude[bot]' }, 'body' => "REVIEWED #{HEAD} BY claude FINDINGS 0 PROVIDER anthropic\n" }]
      .each { |comment| assert_equal FULL, depth([comment]), comment.inspect }
  end

  def test_the_prompt_gets_the_author_report_not_a_later_imitation
    imitation = local_review(login: 'someone-else').merge('html_url' => 'https://example.test/forged')
    assert_equal SHAKA, depth([local_review, imitation])
  end

  # A local review without Claude leaves the hosted review as the PR's only Claude review.
  def test_a_local_review_without_claude_selects_the_full_review_without_waiting
    codex_only = local_review(reviewers: 'codex')

    assert_equal FULL, depth([codex_only], later: [local_review], wait: 5)
  end

  # Older Shaka wrote no reviewer line; a report imitating one below the title is not Shaka's.
  def test_a_missing_or_misplaced_reviewer_line_selects_the_full_review
    attestation = "REVIEWED #{HEAD} BY codex EFFORT medium FINDINGS 1 PROVIDER openai\n"
    misplaced = "# Local Adversarial Review\n\nText\n\n<!-- shaka:local-reviewers #{HEAD} claude -->\n" \
                "#{attestation}"

    assert_equal FULL, depth([local_review(body: "# Local Adversarial Review\n\n#{attestation}")])
    assert_equal FULL, depth([local_review(body: misplaced)])
  end

  def test_a_published_two_reviewer_comment_selects_the_shaka_pass
    claude = round(HEAD, reviewer: 'claude', report: report(HEAD, reviewer: 'claude'))

    assert_equal SHAKA, depth([published_comment([round(HEAD), claude])])
  end

  def test_a_v2_comment_must_end_with_a_valid_footer_before_shortening_review
    valid = local_review
    body = valid.fetch('body')
    invalid = [body.sub(' PROVIDER openai', ''), "#{body}\nMore text.",
               body.sub(' PROVIDER openai', ' PROVIDER anthropic'),
               body.sub('BY codex EFFORT medium', 'BY codex#high EFFORT medium')]

    invalid.each { |text| assert_equal FULL, depth([valid.merge('body' => text)]) }
    assert_equal SHAKA, depth([valid])
  end

  def test_mixed_rounds_credit_the_legacy_provider_literally
    path = report
    File.write(path, "REVIEWED #{HEAD} BY claude/route EFFORT high FINDINGS 0\n")
    legacy = round(reviewer: 'claude/route', report: path, findings: [], legacy_report: true)
    policy = { 'providers' => %w[anthropic openai], 'gaps' => [] }
    part = Shaka::LocalReviewLoopComment.new({ 'rounds' => [legacy, round], 'provider_coverage' => policy }).parts.first
    comment = local_review(key: part.key, body: part.body)

    assert_includes part.body, 'PROVIDERS claude openai -->'
    assert_includes part.body, 'no local review of this commit from `anthropic`'
    assert_equal FULL, depth([comment])
  end

  def test_provider_words_inside_a_legacy_label_do_not_earn_coverage
    label = 'openai/codex PROVIDERS anthropic'
    path = report
    File.write(path, "REVIEWED #{HEAD} BY #{label} EFFORT high FINDINGS 0\n")
    legacy = round(reviewer: label, report: path, findings: [], legacy_report: true)

    comment = published_comment([legacy, round])
    assert_includes comment.fetch('body'), 'openai/codex providers anthropic'
    assert_equal FULL, depth([comment])
    claude = round(reviewer: 'claude', report: report(reviewer: 'claude'))
    assert_equal SHAKA, depth([published_comment([legacy, round, claude])])
  end

  def test_a_retained_v1_round_does_not_hide_v2_anthropic_coverage_when_it_finishes_last
    path = report
    File.write(path, "REVIEWED #{HEAD} BY openai/codex EFFORT high FINDINGS 0\n")
    legacy = round(reviewer: 'openai/codex', report: path, findings: [], legacy_report: true)
    claude = round(reviewer: 'claude', report: report(reviewer: 'claude'))

    assert_equal SHAKA, depth([published_comment([legacy, claude])])
    assert_equal SHAKA, depth([published_comment([claude, legacy])])
  end

  def test_an_unknown_provider_can_close_a_batch_without_earning_anthropic_coverage
    path = report
    File.write(path, "REVIEWED #{HEAD} BY cursor/auto EFFORT UNKNOWN FINDINGS 0 PROVIDER UNKNOWN\n")
    unknown = round(reviewer: 'cursor/auto', report: path, findings: [])
    claude = round(reviewer: 'claude', report: report(reviewer: 'claude'))

    assert_equal FULL, depth([published_comment([unknown])])
    assert_equal SHAKA, depth([published_comment([claude, unknown])])
  end

  def test_unreadable_comments_select_the_full_review
    assert_equal FULL, depth(nil)
  end

  def test_a_local_review_published_during_the_wait_is_found
    assert_equal SHAKA, depth([], later: [local_review], wait: 5)
  end

  COMPANIES = { 'claude' => 'anthropic', 'codex' => 'openai', 'grok' => 'xai',
                'openrouter' => 'deepseek', 'agy' => 'google' }.freeze

  private

  def published_comment(rounds)
    part = Shaka::LocalReviewLoopComment.new({ 'rounds' => rounds }).parts.first
    local_review(key: part.key, body: part.body)
  end

  def local_review(head: HEAD, login: 'author', key: 'local-review-loop-b45c4a9e2c80-77e4a72e9aa7', body: nil,
                   reviewers: 'codex claude')
    companies = reviewers.split.map { |identity| COMPANIES.fetch(identity.split('/').first) }.uniq
    body ||= "# Local Adversarial Review\n\n<!-- shaka:local-reviewers #{head} #{reviewers} " \
             "PROVIDERS #{companies.join(' ')} -->\n\n" \
             "REVIEWED #{head} BY codex EFFORT medium FINDINGS 1 PROVIDER openai\n"
    { 'user' => { 'login' => login }, 'html_url' => REPORT_URL, 'body' => "<!-- shaka:reply:#{key} -->\n#{body}" }
  end

  # A fake gh serves comments.json, then later.json from its second call on; nil makes it fail.
  def depth(comments, later: nil, wait: 0)
    File.write(@output, '')
    install_github(comments, later)
    environment = { 'BASH_ENV' => nil, 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}",
                    'GITHUB_REPOSITORY' => 'o/r', 'GITHUB_OUTPUT' => @output, 'GITHUB_STEP_SUMMARY' => @summary,
                    'REVIEW_PR' => '1', 'REVIEW_HEAD' => HEAD, 'PR_AUTHOR' => 'author',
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
