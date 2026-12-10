# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require_relative 'support/git_template_fixture'
require 'json'
require 'tempfile'
require 'shaka/evidence/command'
require 'shaka/evidence/result'
require 'shaka/local_review'

module EvidenceFixture
  include RepositoryConfigTestHelpers

  def with_checkout(overrides = {})
    with_repository(overrides) do |root|
      GitTemplateFixture.initial_commit(root, message: 'candidate')
      yield root, GitTemplateFixture.head_sha(root)
    end
  end

  def git(root, *)
    output, error, status = Open3.capture3('git', '-C', root, *)
    assert_predicate status, :success?, error
    output.strip
  end

  def commit(root)
    git(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
        'commit', '--quiet', '-m', 'candidate')
  end

  def run_check(root, ref, command: 'test', arguments: [], expected_exit: 0)
    output, _error = capture_io do
      assert_equal expected_exit, Shaka::Evidence::Command.run(
        ['run', '--root', root, '--ref', ref, '--repository', 'shakacode/shaka', '--command', command, *arguments]
      )
    end
    JSON.parse(output)
  end

  def bind(root, ref, head, result)
    Shaka::Evidence::Result.bind(result, root:, ref:, head:, repository: 'shakacode/shaka')
  end

  def review_check(root, ref, reviewer: 'openai/codex')
    Tempfile.create(['shaka-review-evidence-', '.md']) do |report|
      report.write("Findings: none\nREVIEWED #{ref} BY #{reviewer} EFFORT medium FINDINGS 0\n")
      report.flush
      output, _error = capture_io do
        assert_equal 0, Shaka::LocalReview.run(review_arguments(root, ref, report.path, reviewer:))
      end
      JSON.parse(output)
    end
  end

  def review_arguments(root, ref, report, reviewer: 'openai/codex')
    ['check', '--head', ref, '--reviewer', reviewer, '--report', report,
     '--root', root, '--settings-ref', ref, '--repository', 'shakacode/shaka']
  end

  private

  def verify(root, head, ref: head, **paths)
    args = ['verify', '--root', root, '--ref', ref, '--repository', 'shakacode/shaka', '--head', head]
    paths.each { |kind, path| args.push("--#{kind}", path) }
    output, = capture_io { Shaka::Evidence::Command.run(args) }
    JSON.parse(output)
  end

  def with_results(validation:, review:)
    Tempfile.create(['shaka-validation-', '.json']) do |validation_file|
      Tempfile.create(['shaka-review-', '.json']) do |review_file|
        validation_file.write(JSON.generate(validation))
        review_file.write(JSON.generate(review))
        validation_file.flush
        review_file.flush
        yield validation: validation_file.path, review: review_file.path
      end
    end
  end
end
