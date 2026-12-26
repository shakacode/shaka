# frozen_string_literal: true

require_relative 'support/kept_results_fixture'

# Stale or partial results that are not a wording change still stop publication.
class PublicationKeptResultsRefusalTest < Minitest::Test
  include EvidenceFixture
  include KeptResultsFixture

  def test_results_that_failed_for_another_reason_still_refuse_publication
    with_checkout do |root, ref|
      review = review_check(root, ref)
      failed = run_check(root, ref, command: 'validate').merge('status' => 'not_completed')
      with_results(failed, review) do |options|
        assert_raises(Shaka::Error) { prepare(root, ref, options, body: body(ref)) }
      end
    end
  end

  # A republish that supplies only some results is not a wording change, so it still needs them all.
  def test_a_missing_required_result_still_refuses_publication
    with_checkout do |root, ref|
      with_results(run_check(root, ref, command: 'validate'), review_check(root, ref)) do |options|
        assert_raises(Shaka::Error) { prepare(root, ref, options.except(:review), body: body(ref)) }
        changed_relevant_code do
          assert_raises(Shaka::Error) { prepare(root, ref, options.except(:review), body: body(ref)) }
        end
      end
    end
  end

  def test_a_supplied_failure_is_not_dropped_for_the_earlier_pass
    with_checkout do |root, ref|
      failed = run_check(root, ref, command: 'validate').merge('exit_code' => 1)
      stale = review_check(root, ref)
      stale.fetch('public_settings')['merge.preference'] = 'ask'
      with_results(failed, stale) do |options|
        assert_raises(Shaka::Error) { prepare(root, ref, options, body: body(ref)) }
      end
    end
  end

  def test_stale_results_without_a_published_line_still_refuse_publication
    with_checkout do |root, ref|
      with_results(run_check(root, ref, command: 'validate'), review_check(root, ref)) do |options|
        changed_relevant_code do
          assert_raises(Shaka::Error) { prepare(root, ref, options, body: nil) }
        end
      end
    end
  end
end
