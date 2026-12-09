# frozen_string_literal: true

require_relative 'private_delivery_helper'

module PrivateReviewerSettingsFixture
  include PrivateDeliveryFixture

  private

  # The reviewer's instructions, without the diff that follows them.
  def instructions
    JSON.parse(File.read(File.join(@state, 'reviewer.json')))['prompt'].split('SUPPORTING SOURCE DATA').first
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

class PrivateReviewSettingsTest < Minitest::Test
  include PrivateReviewerSettingsFixture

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

  def commit_prompt(text)
    File.write(File.join(@root, 'review.md'), text)
    commit(@root)
  end

  def settings_files
    _, fingerprint, = Shaka::Evidence::Inputs.capture(root: @root, ref: @ref, repository: 'owner/repo')
    fingerprint.fetch('components').fetch('files')
  end
end

class LegacyPrivateReviewerSettingsTest < Minitest::Test
  include PrivateReviewerSettingsFixture

  def test_direct_review_refuses_the_legacy_private_contract_until_migrated
    with_trial do
      prepare_private_review
      downgrade_private_review
      write_executable(@state, 'claude', delivery_reviewer)
      assert_legacy_review_refused
      migrate_and_review_privately
    end
  end

  private

  def assert_legacy_review_refused
    output, _, status = direct_private_review
    refute_predicate status, :success?
    assert_includes JSON.parse(output).fetch('reason'), 'upgrades version 1'
    refute_path_exists File.join(@state, 'reviewer.json')
    refute_path_exists File.join(@state, 'ledger.json')
  end

  def downgrade_private_review
    update_private do |data|
      data['version'] = 1
      entry = data['review']['local_review_agents'].first
      entry.delete('cli')
      entry.merge!('provider' => 'anthropic', 'model_family' => 'claude')
    end
  end

  def direct_private_review
    environment = { 'PATH' => "#{@state}:#{ENV.fetch('PATH')}", 'HOME' => @state,
                    'REVIEW_TRACE' => File.join(@state, 'reviewer.json') }
    Open3.capture3(environment, *PrivateDeliveryFixture::COMMAND, 'review', 'run', '--root', @root,
                   '--base', @ref, '--head', @ref, '--criteria-ref', @ref, '--reviewer', 'claude',
                   '--ledger', File.join(@state, 'ledger.json'))
  end

  def migrate_and_review_privately
    out, err, migration = Open3.capture3(*PrivateDeliveryFixture::COMMAND, 'seam', 'migrate', '--apply',
                                         '--root', @root, '--ref', @ref)
    assert_predicate migration, :success?, "#{out}\n#{err}"
    output, error, status = direct_private_review
    assert_predicate status, :success?, "#{output}\n#{error}"
    assert_reviewer_arguments(['--model', 'claude-opus-4-6'])
    assert_includes instructions, 'PRIVATE INSTRUCTIONS'
  end
end

class PrivateReviewerPublicationTest < Minitest::Test
  include PrivateDeliveryFixture

  TASK_MODEL = 'synthetic-task-review-route'
  ROUTED_MODEL = 'claude-sonnet-5-5'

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

  def test_shared_settings_keep_a_separate_task_model_private
    assert_task_model_is_private('--model', TASK_MODEL, '--effort', 'high')
  end

  def test_shared_settings_keep_an_inline_task_model_private
    assert_task_model_is_private('--reviewer', "claude/#{TASK_MODEL}#high")
  end

  def test_shared_settings_keep_a_published_model_visible
    with_trial do
      configure_private_reviewer(TASK_MODEL, 'Public reviewer cue', effort: 'high')
      publish_trial_settings
      _, bundle = publish_private_review_description('--model', TASK_MODEL)

      assert_includes File.read(File.join(@state, 'published.md')), "claude/#{TASK_MODEL}#high"
      assert_includes Shaka::LocalReviewLoopComment.new(bundle).render, "claude/#{TASK_MODEL}#high"
    end
  end

  private

  def assert_task_model_is_private(*options)
    with_trial do
      publish_trial_settings
      result, bundle = publish_private_review_description(*options)

      assert_reviewer_arguments(['--model', TASK_MODEL], ['--effort', 'high'])
      assert_equal "claude/#{TASK_MODEL}#high", result.fetch('reviewer')
      assert_equal TASK_MODEL, result.fetch('requested_model')
      assert_equal ROUTED_MODEL, result.fetch('model')
      assert_includes Shaka::LocalReviewLoopComment.new(bundle).render, ROUTED_MODEL
      assert_public_private_review(bundle, TASK_MODEL, 'Synthetic internal review cue', effort: 'high')
    end
  end

  def publish_trial_settings
    git(@root, 'add', '-f', '.agents/shaka')
    commit(@root)
    @ref = git(@root, 'rev-parse', 'HEAD')
    initialize_api
  end

  def delivery_reviewer
    super.sub('JSON.generate(result: report)',
              "JSON.generate(result: report, model: '#{ROUTED_MODEL}')")
  end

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
