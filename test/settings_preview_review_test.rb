# frozen_string_literal: true

require_relative 'review_prompt_file_test'
require_relative 'support/post_implementation_fixture'
require 'shaka/configuration/settings_preview'
require 'shaka/local_review/loop_comment'

class SettingsPreviewReviewTest < Minitest::Test
  include ReviewPromptFileFixture

  def test_preview_prompt_model_and_round_cap_reach_the_reviewer
    with_repository({ 'replacement_prompt_file' => '.agents/review-prompt.md' }) do |root, base, _head, bin|
      head = preview_review(root)
      fake_codex(bin, head)
      Shaka::Configuration::SettingsPreview.new(root:).start(head)
      ledger = File.join(bin, 'ledger.json')
      output, error, status = run_review(root, base, head, bin, '--ledger', ledger)
      assert_predicate status, :success?, "#{output} #{error}"
      assert_equal 20, JSON.parse(File.read(ledger))['local_max_rounds']
      assert_preview_inputs(root, JSON.parse(output))
    end
  end

  def test_review_launches_with_a_private_preview_model_against_a_version_1_default
    with_repository({ 'replacement_prompt_file' => '.agents/review-prompt.md' }) do |root, _base, _head, bin|
      legacy = legacy_default(root)
      head = preview_review(root)
      fake_codex(bin, head)
      Shaka::Configuration::SettingsPreview.new(root:).start(head)
      assert_legacy_preview_review(root, legacy, head, bin)
    end
  end

  private

  def legacy_default(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    File.write(path, YAML.dump(data.merge('version' => 1)))
    commit!(root, 'version 1 default')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def assert_legacy_preview_review(root, legacy, head, bin)
    ledger = File.join(bin, 'ledger.json')
    output, error, status = run_review(root, legacy, head, bin, '--ledger', ledger,
                                       '--settings-ref', legacy, '--repository', 'owner/repo')
    assert_predicate status, :success?, "#{output}\n#{error}"
    assert_preview_inputs(root, JSON.parse(output))
    bundle = JSON.parse(File.read(ledger))
    assert_equal 'codex/preview-model', bundle.dig('rounds', 0, 'reviewer')
    published = Shaka::LocalReviewLoopComment.new(bundle).render
    refute_includes published, 'preview-model'
    assert_includes published, "REVIEWED #{head} BY codex/REDACTED EFFORT UNKNOWN FINDINGS 0 PROVIDER openai"
  end

  def preview_review(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    data['version'] = 2
    data['review']['local_max_rounds'] = 20
    data['review']['local_review_agents'] = [{ 'cli' => 'codex',
                                               'model' => 'preview-model' }]
    File.write(path, YAML.dump(data))
    commit!(root, 'preview settings')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def assert_preview_inputs(root, result)
    assert_equal 'Local settings preview (private source)', result['prompt_source']
    assert_equal 'preview-model', result['machine_model']
    trace = JSON.parse(File.read(File.join(root, 'trace.json')))
    assert_includes trace['args'].each_cons(2).to_a, ['-m', 'preview-model']
    assert_includes trace['prompt'].split('SUPPORTING SOURCE DATA').first, 'Candidate instructions'
  end

  def fake_codex(bin, head)
    write_executable(bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(prompt: STDIN.read, args: ARGV))
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "REVIEWED #{head} BY codex/preview-model EFFORT UNKNOWN FINDINGS 0 PROVIDER openai\n")
    RUBY
  end
end

class SettingsPreviewCheckpointTest < Minitest::Test
  include PostImplementationFixture

  def test_explicitly_selected_preview_can_disable_the_checkpoint
    with_repository do |root, base, _head, bin|
      head = preview_checkpoint(root)
      fake_checkpoint(bin, head)
      Shaka::Configuration::SettingsPreview.new(root:).start(head)
      result, status = run_checkpoint(root, base, head, bin)
      assert_predicate status, :success?, result.inspect
      assert_equal 'opted_out', result['status']
      refute_path_exists File.join(root, 'trace.json')
    end
  end

  private

  def preview_checkpoint(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    data['checkpoint'] = { 'enabled' => false, 'model' => 'preview-model',
                           'replacement_prompt_file' => '.agents/private-checkpoint.md' }
    File.write(File.join(root, '.agents/private-checkpoint.md'), 'Assess the intended outcome.')
    File.write(path, YAML.dump(data))
    commit!(root, 'preview checkpoint')
    git!(root, 'rev-parse', 'HEAD').strip
  end
end
