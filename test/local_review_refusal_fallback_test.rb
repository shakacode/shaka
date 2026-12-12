# frozen_string_literal: true

require_relative 'test_helper'
require 'tmpdir'
require 'yaml'
require 'shaka/local_review/refusal_fallback'

# After an account refuses a reviewer's model, a fallback in this machine's reviewer list is the
# user's choice, so the refusal permits a skip only when one exists.
class LocalReviewRefusalFallbackTest < Minitest::Test
  # Stands in for the runner: the reviewer it ran and the repository settings it read.
  class Run
    include Shaka::LocalReviewRefusalFallback

    attr_reader :root, :effective_review, :reviewer_identity

    def initialize(root, reviewer)
      @root = root
      @effective_review = { 'local_review_agents' => [{ 'provider' => 'openai', 'model_family' => 'codex',
                                                        'model' => 'gpt-6-sol' }] }
      @reviewer_identity = Shaka::ReviewAttestation.parse(reviewer)
    end

    def call(result) = with_refusal_fallback(result)
  end

  REFUSED = { 'status' => 'not_completed', 'failure_cause' => 'account_model_refused',
              'skip_evidence' => 'not_eligible', 'guidance' => 'Ask the user.' }.freeze

  def test_a_listed_fallback_lets_the_refusal_permit_a_skip
    result = with_list([{ 'cli' => 'codex', 'model' => 'gpt-6-astra' }]) do |root|
      Run.new(root, 'codex/gpt-6-sol').call(REFUSED)
    end

    assert_equal 'confirmed', result.fetch('skip_evidence')
    assert_includes result.fetch('guidance'), '--unavailable'
  end

  def test_without_another_fallback_the_user_still_chooses
    result = with_list([]) { |root| Run.new(root, 'codex/gpt-6-sol').call(REFUSED) }

    assert_equal REFUSED, result
  end

  # The refused reviewer cannot be its own substitute.
  def test_a_refused_fallback_does_not_count_as_another
    list = [{ 'cli' => 'codex', 'model' => 'gpt-6-astra' }]
    result = with_list(list) { |root| Run.new(root, 'codex/gpt-6-astra').call(REFUSED) }

    assert_equal 'not_eligible', result.fetch('skip_evidence')
  end

  def test_a_completed_launch_returns_nothing
    assert_nil(with_list([{ 'cli' => 'codex', 'model' => 'gpt-6-astra' }]) { |root| Run.new(root, 'codex').call(nil) })
  end

  def test_other_failures_are_unchanged
    other = REFUSED.except('failure_cause')
    result = with_list([{ 'cli' => 'codex', 'model' => 'gpt-6-astra' }]) do |root|
      Run.new(root, 'codex/gpt-6-sol').call(other)
    end

    assert_equal other, result
  end

  private

  def with_list(reviewers)
    Dir.mktmpdir('shaka-refusal-root') do |root|
      Dir.mktmpdir('shaka-refusal-home') do |home|
        path = File.join(home, '.agents/shaka/local-reviewers.yml')
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, YAML.dump('version' => 1, 'reviewers' => reviewers))
        with_home(home) { yield root }
      end
    end
  end

  def with_home(home)
    original = Dir.home
    ENV['HOME'] = home
    yield
  ensure
    ENV['HOME'] = original
  end
end
