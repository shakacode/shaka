# frozen_string_literal: true

require_relative 'private_delivery_helper'

class PrivateReviewSettingsTest < Minitest::Test
  include PrivateDeliveryFixture

  def test_private_instructions_reach_the_reviewer_and_explicit_choices_still_win
    with_trial do
      prepare_private_review
      result = JSON.parse(review_result('--model', 'claude-sonnet-4-6', '--effort', 'medium'))
      assert_reviewer_arguments(['--model', 'claude-sonnet-4-6'], ['--effort', 'medium'])
      assert_includes instructions, 'PRIVATE INSTRUCTIONS'
      assert_equal 'Individual settings (private source)', result['prompt_source']
    end
  end

  def test_reviewer_specific_private_instructions_replace_the_common_ones
    with_trial do
      prepare_private_review
      File.write(File.join(@root, '.agents/shaka/claude.md'), 'CLAUDE ONLY')
      update_private do |data|
        data['review']['local_review_agents'][0]['replacement_prompt_file'] = '.agents/shaka/claude.md'
      end
      review_result
      assert_includes instructions, 'CLAUDE ONLY'
      refute_includes instructions, 'PRIVATE INSTRUCTIONS'
    end
  end

  def test_tracked_review_prompt_reads_default_branch_bytes_after_a_branch_changes_it
    with_trial do
      commit_prompt('TRUSTED REVIEW RULES')
      @ref = git(@root, 'rev-parse', 'HEAD')
      update_private { |data| data['review']['replacement_prompt_file'] = 'review.md' }
      commit_prompt('CANDIDATE REVIEW RULES')
      result = JSON.parse(review_result(head: git(@root, 'rev-parse', 'HEAD')))
      assert_equal 'review.replacement_prompt_file review.md', result['prompt_source']
      assert_includes instructions, 'TRUSTED REVIEW RULES'
      refute_includes instructions, 'CANDIDATE REVIEW RULES'
    end
  end

  def test_private_round_limit_stops_the_review_loop
    with_trial do
      update_private { |data| data['review']['local_max_rounds'] = 1 }
      ledger = ['--ledger', File.join(@state, 'ledger.json')]
      review_result(*ledger)
      commit_prompt('A later change')
      review_result(*ledger, head: git(@root, 'rev-parse', 'HEAD'), error: 'round cap (1) reached')
    end
  end

  def test_private_prompt_edit_changes_the_settings_fingerprint
    with_trial do
      prepare_private_review
      before = settings_files
      File.write(File.join(@root, '.agents/shaka/review.md'), 'REVISED INSTRUCTIONS')
      refute_equal before, settings_files
    end
  end

  private

  # The reviewer's instructions, without the diff that follows them.
  def instructions
    JSON.parse(File.read(File.join(@state, 'reviewer.json')))['prompt'].split('SUPPORTING SOURCE DATA').first
  end

  def commit_prompt(text)
    File.write(File.join(@root, 'review.md'), text)
    commit(@root)
  end

  def settings_files
    _, fingerprint, = Shaka::Evidence::Inputs.capture(root: @root, ref: @ref, repository: 'owner/repo')
    fingerprint.fetch('components').fetch('files')
  end

  def prepare_private_review
    File.write(File.join(@root, '.agents/shaka/review.md'), 'PRIVATE INSTRUCTIONS')
    update_private do |data|
      data['review']['replacement_prompt_file'] = '.agents/shaka/review.md'
      data['review']['local_review_agents'] = [{ 'cli' => 'claude',
                                                 'model' => 'claude-opus-4-6', 'effort' => 'high' }]
    end
  end
end

class PrivateReviewerPublicationTest < Minitest::Test
  include PrivateDeliveryFixture

  def test_an_embedded_effort_override_keeps_the_same_private_model_redacted
    assert_private_effort_override('--reviewer', 'claude/synthetic-private-review-route#high')
  end

  def test_a_separate_effort_override_keeps_the_same_private_model_redacted
    assert_private_effort_override('--effort', 'high')
  end

  def test_public_delivery_preserves_the_attestation_without_private_reviewer_settings
    with_trial do
      model = 'synthetic-private-review-route'
      hint = 'Synthetic internal review cue'
      configure_private_reviewer(model, hint)
      result, bundle = publish_private_review_description

      assert_equal "claude/#{model}", result.fetch('reviewer')
      assert_equal result.fetch('reviewer'), bundle.fetch('rounds').first.fetch('reviewer')
      assert_public_private_review(bundle, model, hint)
    end
  end

  private

  def assert_private_effort_override(*options)
    with_trial do
      model = 'synthetic-private-review-route'
      hint = 'Synthetic internal review cue'
      configure_private_reviewer(model, hint, effort: 'medium')
      result, bundle = publish_private_review_description(*options)

      assert_equal "claude/#{model}#high", result.fetch('reviewer')
      assert_equal result.fetch('reviewer'), bundle.fetch('rounds').first.fetch('reviewer')
      assert_public_private_review(bundle, model, hint, effort: 'high')
    end
  end

  def configure_private_reviewer(model, hint, effort: nil)
    update_private do |data|
      data['review']['local_review_agents'] = [{ 'cli' => 'claude', 'model' => model,
                                                 'hint' => hint, 'effort' => effort }.compact]
    end
  end

  def publish_private_review_description(*options)
    validation = File.join(@state, 'validation.json')
    review = File.join(@state, 'review.json')
    ledger = File.join(@state, 'ledger.json')
    File.write(validation, validation_result)
    File.write(review, review_result('--ledger', ledger, *options))
    publish_description(validation, review)
    [JSON.parse(File.read(review)), JSON.parse(File.read(ledger))]
  end

  def assert_public_private_review(bundle, model, hint, effort: 'UNKNOWN')
    description = File.read(File.join(@state, 'published.md'))
    review = Shaka::LocalReviewLoopComment.new(bundle).render
    [description, review].each do |body|
      refute_includes body, model
      refute_includes body, hint
    end
    footer = "REVIEWED #{@ref} BY claude/REDACTED"
    assert_match(/#{Regexp.escape(footer)}(?:#high)? EFFORT #{effort} FINDINGS 0 PROVIDER anthropic\z/, review.strip)
  end
end
