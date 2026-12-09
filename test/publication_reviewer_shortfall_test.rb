# frozen_string_literal: true

require_relative 'evidence_fixture'
require 'shaka/publication/settings'
require 'shaka/review_coverage'

# Builds a bound set of validation and review results for description publication.
module PublicationReviewerShortfallFixture
  include EvidenceFixture

  private

  def shortfall(configured, completed, missing)
    { 'configured' => configured, 'completed' => completed, 'missing' => missing }
  end

  # Each round is [reviewer, head, settings]; a supplied reviewer's result names its round at :head
  # unless it was rebuilt.
  def prepared_shortfall(review, rounds: [], supplied: ['codex'], rebuilt: [])
    with_checkout('review' => review_policy(review)) do |root, ref|
      Dir.mktmpdir do |directory|
        ledger = ledger_file(directory, rounds, ref)
        reviews = supplied.map { |reviewer| in_ledger(review_check(root, ref, reviewer:), ledger, ref, rebuilt) }
        with_results(directory, run_check(root, ref, command: 'validate'), reviews) do |options|
          return prepare(root, ref, options).reviewer_shortfall
        end
      end
    end
  end

  def prepare(root, ref, options)
    pull = { 'changed_files' => 0, 'head' => { 'sha' => ref }, 'base' => { 'sha' => ref } }
    Shaka::PublicationSettings.prepare(root:, ref:, pull:, options: options.merge(root:), github: empty_diff)
  end

  def ledger_file(directory, rounds, ref)
    path = File.join(directory, 'ledger.json')
    entries = rounds.map do |reviewer, head, settings|
      { 'head' => head == :head ? ref : head, 'reviewer' => reviewer, 'settings' => settings }
    end
    File.write(path, JSON.generate('version' => 3, 'rounds' => entries))
    path
  end

  def in_ledger(result, ledger, head, rebuilt)
    return result if rebuilt.include?(result['reviewer'])

    rounds = JSON.parse(File.read(ledger)).fetch('rounds')
    index = rounds.index { |round| round == { 'head' => head, 'reviewer' => result['reviewer'], 'settings' => 'now' } }
    index ? result.merge('ledger' => ledger, 'round' => index + 1) : result
  end

  def empty_diff
    Object.new.tap do |github|
      def github.repository = 'shakacode/shaka'
      def github.number = 1
      def github.api_list(_path) = []
    end
  end

  def with_results(directory, validation, reviews)
    paths = [validation, *reviews].each_with_index.map do |result, index|
      File.join(directory, "result-#{index}.json").tap { |path| File.write(path, JSON.generate(result)) }
    end
    yield validation: paths.take(1), review: paths.drop(1)
  end
end

# https://github.com/shakacode/shaka/issues/887: the description compares the reviews that completed
# with the reviewers the trusted settings configure, so a reviewer that could not run stays visible.
class PublicationReviewerShortfallTest < Minitest::Test
  include PublicationReviewerShortfallFixture

  COVERAGE = { 'provider_coverage' => %w[anthropic openai] }.freeze

  # A reviewer from a provider the setting does not list covers no listed one.
  def test_coverage_counts_only_the_listed_providers_that_reviewed
    assert_nil Shaka::ReviewCoverage.shortfall(COVERAGE, %w[codex claude])
    assert_equal shortfall(2, 1, ['anthropic']), Shaka::ReviewCoverage.shortfall(COVERAGE, %w[codex grok])
  end

  # A reviewer whose results were supplied twice still counts as one reviewer.
  def test_without_coverage_the_reviewer_count_is_compared
    count = { 'local_review_count' => 2 }

    assert_nil Shaka::ReviewCoverage.shortfall({}, ['codex'])
    assert_equal shortfall(2, 1, []), Shaka::ReviewCoverage.shortfall(count, ['codex'])
    assert_equal shortfall(2, 1, []), Shaka::ReviewCoverage.shortfall(count, %w[codex codex])
  end

  # The fixture's one bound review is a host-reported codex review, which counts.
  def test_publication_compares_the_bound_reviews_with_the_trusted_settings
    assert_nil prepared_shortfall({})
    assert_equal shortfall(2, 1, []), prepared_shortfall({ 'local_review_count' => 2 })
    assert_equal shortfall(2, 1, ['anthropic']), prepared_shortfall(COVERAGE)
  end

  # https://github.com/shakacode/shaka/pull/955 passed only Codex's result after Claude reviewed the same
  # commit, and its description said Claude had not.
  def test_publication_refuses_results_that_leave_out_a_reviewer_of_the_same_batch
    rounds = [['claude', :head, 'now'], ['codex', :head, 'now']]
    error = assert_raises(Shaka::Error) { prepared_shortfall(COVERAGE, rounds:) }

    assert_includes error.message, 'claude'
    assert_includes error.message, '`review check`'
    assert_nil prepared_shortfall(COVERAGE, rounds:, supplied: %w[codex claude])
  end

  # A lost result rebuilt with `review check` names no ledger round, yet still covers its reviewer.
  def test_publication_accepts_a_rebuilt_result_for_a_reviewer_of_the_batch
    rounds = [['claude', :head, 'now'], ['codex', :head, 'now']]

    assert_nil prepared_shortfall(COVERAGE, rounds:, supplied: %w[codex claude],
                                            rebuilt: ['claude'])
  end

  def test_publication_requires_both_case_distinct_review_results
    reviewers = %w[codex/GPT-6-sol#medium codex/gpt-6-sol#medium]
    rounds = reviewers.map { |reviewer| [reviewer, :head, 'now'] }
    policy = { 'local_review_count' => 2 }
    reviewers.each do |reviewer|
      error = assert_raises(Shaka::Error) { prepared_shortfall(policy, rounds:, supplied: [reviewer]) }
      assert_includes error.message, (reviewers - [reviewer]).first
    end
    assert_nil prepared_shortfall(policy, rounds:, supplied: reviewers)
  end

  def test_publication_counts_case_distinct_modern_host_reviews
    reviewers = %w[openai/Route#medium openai/route#medium]
    policy = { 'local_review_count' => 2 }

    assert_nil prepared_shortfall(policy, supplied: reviewers)
    assert_equal shortfall(2, 1, []), prepared_shortfall(policy, supplied: %w[openai/Route#medium OpenAI/Route#medium])
  end

  def test_publication_counts_embedded_and_separate_effort_once
    reviewers = %w[codex/Route codex/Route#medium]

    assert_equal shortfall(2, 1, []), prepared_shortfall({ 'local_review_count' => 2 }, supplied: reviewers)
  end

  # A review of another commit, or one under settings since replaced, belongs to another batch.
  def test_publication_keeps_the_gap_for_rounds_outside_the_supplied_batch
    rounds = [['claude', 'b' * 40, 'now'], ['claude', :head, 'before'],
              ['codex', :head, 'now']]

    assert_equal shortfall(2, 1, ['anthropic']), prepared_shortfall(COVERAGE, rounds:)
  end
end

class PublicationMixedFormatShortfallTest < Minitest::Test
  include PublicationReviewerShortfallFixture

  def test_publication_counts_both_formats_with_the_same_reviewer_label
    with_checkout('review' => review_policy('local_review_count' => 2)) do |root, ref|
      Dir.mktmpdir do |directory|
        assert_mixed_format_shortfall(root, ref, directory)
      end
    end
  end

  def test_publication_detects_omitted_legacy_review_with_a_current_namesake
    with_checkout('review' => review_policy('local_review_count' => 2)) do |root, ref|
      Dir.mktmpdir { |directory| assert_omitted_legacy_review(root, ref, directory) }
    end
  end

  private

  def assert_mixed_format_shortfall(root, ref, directory)
    validation = run_check(root, ref, command: 'validate')
    current = review_check(root, ref, reviewer: 'claude/route', effort: 'UNKNOWN')
    legacy = review_check(root, ref, reviewer: 'claude/route', effort: 'UNKNOWN', legacy: true)
    with_results(directory, validation, [current, legacy]) do |options|
      assert_nil prepare(root, ref, options).reviewer_shortfall
    end
    with_results(directory, validation, [current, current]) do |options|
      assert_equal shortfall(2, 1, []), prepare(root, ref, options).reviewer_shortfall
    end
  end

  def assert_omitted_legacy_review(root, ref, directory)
    validation = run_check(root, ref, command: 'validate')
    reviewer = 'claude/route'
    ledger = mixed_ledger(directory, ref, reviewer)
    current = review_check(root, ref, reviewer:, effort: 'UNKNOWN').merge('ledger' => ledger, 'round' => 2)
    with_results(directory, validation, [current]) do |options|
      error = assert_raises(Shaka::Error) { prepare(root, ref, options) }
      assert_includes error.message, 'claude/route (legacy) also reviewed this commit'
    end
    legacy = review_check(root, ref, reviewer: 'claude/Route', effort: 'UNKNOWN', legacy: true)
    with_results(directory, validation, [current, legacy]) { |options| assert_no_shortfall(root, ref, options) }
  end

  def assert_no_shortfall(root, ref, options) = assert_nil prepare(root, ref, options).reviewer_shortfall

  def mixed_ledger(directory, ref, reviewer)
    path = ledger_file(directory, [['claude/Route', :head, 'now'], [reviewer, :head, 'now']], ref)
    content = JSON.parse(File.read(path))
    legacy = File.join(directory, 'retained.md')
    File.write(legacy, "REVIEWED #{ref} BY claude/Route EFFORT UNKNOWN FINDINGS 0\n")
    content.fetch('rounds').first.merge!('report' => legacy, 'report_sha256' => Digest::SHA256.file(legacy).hexdigest)
    File.write(path, JSON.generate(content))
    path
  end
end
