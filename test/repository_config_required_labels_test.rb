# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/repository_config'

class RepositoryConfigRequiredLabelsTest < Minitest::Test
  def test_rejects_conflicting_and_padded_required_labels
    ['Hold', 'Awaiting-QA', 'Merge-Approved', ' qa-approved'].each do |label|
      policy = { 'preference' => 'ask', 'required_labels' => [label] }
      error = assert_raises(Shaka::Error) { Shaka::RepositoryConfig::MergeSchema.new(policy).validate }
      assert_includes error.message, label.inspect
    end
  end

  def test_an_existing_qa_named_hold_survives_when_required_labels_are_disabled
    policy = { 'preference' => 'ask', 'hold_labels' => ['awaiting-qa'] }
    Shaka::RepositoryConfig::MergeSchema.new(policy).validate
    enabled = policy.merge('required_labels' => ['qa-approved'])

    error = assert_raises(Shaka::Error) { Shaka::RepositoryConfig::MergeSchema.new(enabled).validate }
    assert_includes error.message, 'conflicts with the required-label status awaiting-qa'
  end
end
