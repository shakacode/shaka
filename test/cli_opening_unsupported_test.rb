# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require 'json'
require 'rbconfig'

class CliOpeningUnsupportedTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Pull requests explain the outcome first.'

  def test_unlisted_reviewer_falls_back_with_a_clear_reason
    review = review_policy('local_review_agents' => [{ 'cli' => 'codex' }])
    with_repository('pr_description' => { 'opening_check' => {} }, 'review' => review) do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        output, error, status = run_description(dir, root:, reviewer: 'grok')
        assert_predicate status, :success?, error
        assert_equal 'host_check', JSON.parse(output).dig('opening', 'status')
        assert_includes JSON.parse(output).dig('opening', 'reason'), 'not configured for this repository'
      end
    end
  end
end
