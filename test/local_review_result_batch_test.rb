# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/local_review/result_batch'

class LocalReviewResultBatchTest < Minitest::Test
  def test_reviews_only_require_the_original_ledger_when_a_result_names_one
    Dir.mktmpdir do |directory|
      original = { 'ledger' => File.join(directory, 'relocated-ledger.json'), 'reviewer' => 'openai/codex' }
      reviews = [{ 'original' => original }]
      error = assert_raises(Shaka::Error) do
        Shaka::LocalReviewResultBatch.require_complete!(reviews, root: directory, require_ledger: true)
      end

      assert_includes error.message, 'Restore the original review ledger'
      assert_nil Shaka::LocalReviewResultBatch.require_complete!(reviews, root: directory, require_ledger: false)
    end
  end

  def test_report_only_evidence_cannot_stand_in_for_a_complete_ledger_batch
    original = { 'reviewer' => 'openai/codex', 'status' => 'reported' }
    reviews = [{ 'original' => original }]

    assert_raises(Shaka::Error) { verify(Dir.pwd, reviews) }
    assert_nil Shaka::LocalReviewResultBatch.require_complete!(reviews, root: Dir.pwd, require_ledger: false)
  end

  def test_a_completed_cli_review_requires_a_ledger_in_review_only_verification
    original = { 'reviewer' => 'openai/codex', 'status' => 'completed' }

    error = assert_raises(Shaka::Error) { verify(Dir.pwd, [{ 'original' => original }]) }
    assert_includes error.message, 'review run --ledger'
  end

  def test_a_replacement_ledger_cannot_claim_its_reviewers_are_the_original_batch
    with_ledger(id: 'replacement') do |root, _ledger, reviews|
      assert_raises(Shaka::Error) { verify(root, reviews) }
    end
  end

  def test_a_partial_ledger_from_before_recording_does_not_show_the_complete_batch
    with_ledger(recorded: false) { |root, _ledger, reviews| assert_raises(Shaka::Error) { verify(root, reviews) } }
    with_ledger { |root, _ledger, reviews| assert_nil verify(root, reviews) }
  end

  def test_review_only_evidence_refuses_to_combine_different_ledgers
    with_ledger do |root, ledger, _reviews|
      first = recorded_reviews(ledger, 'original', ['same'])
      other_ledger = File.join(File.dirname(ledger), 'other.json')
      second = recorded_reviews(other_ledger, 'other', ['same'])

      error = assert_raises(Shaka::Error) { verify(root, [first.first, second.last]) }

      assert_includes error.message, 'one recorded review batch'
      assert_nil verify(root, first)
    end
  end

  def test_review_only_evidence_refuses_to_combine_settings_batches_in_one_ledger
    with_ledger do |root, ledger, _reviews|
      first, second = recorded_reviews(ledger, 'original', %w[earlier current]).each_slice(2).to_a

      assert_raises(Shaka::Error) { verify(root, [first.first, second.last]) }
      assert_nil verify(root, second)
    end
  end

  def test_an_external_ledger_symlink_into_the_checkout_is_refused_before_parsing
    with_ledger do |root, ledger, reviews|
      candidate = File.join(root, 'ledger.json')
      File.write(candidate, 'candidate file must not be parsed')
      File.unlink(ledger)
      File.symlink(candidate, ledger)

      error = assert_raises(Shaka::Error) { verify(root, reviews) }
      assert_includes error.message, 'resolves inside candidate checkout'
    end
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip 'Filesystem does not allow symlinks'
  end

  private

  def verify(root, reviews)
    Shaka::LocalReviewResultBatch.require_complete!(reviews, root:, require_ledger: true)
  end

  def recorded_reviews(ledger, id, settings)
    reviewers = %w[openai/codex anthropic/claude]
    rounds = settings.flat_map do |setting|
      reviewers.map do |reviewer|
        { 'head' => 'a' * 40, 'reviewer' => reviewer, 'settings' => setting, 'findings' => [] }
      end
    end
    File.write(ledger, JSON.generate('id' => id, 'rounds' => rounds))
    rounds.map.with_index(1) do |round, number|
      { 'original' => round.merge('ledger' => ledger, 'ledger_id' => id, 'round' => number) }
    end
  end

  def with_ledger(id: 'original', recorded: true)
    Dir.mktmpdir do |directory|
      root = File.join(directory, 'candidate')
      Dir.mkdir(root)
      ledger = File.join(directory, 'ledger.json')
      round = { 'head' => 'a' * 40, 'reviewer' => 'openai/codex' }
      File.write(ledger, JSON.generate('id' => id, 'rounds' => [recorded ? round.merge('findings' => []) : round]))
      result = round.merge('ledger' => ledger, 'ledger_id' => 'original', 'round' => 1)
      yield root, ledger, [{ 'original' => result }]
    end
  end
end
