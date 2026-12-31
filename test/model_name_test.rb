# frozen_string_literal: true

require_relative 'provenance_history_test'
require 'shaka/checkpoint'
require 'shaka/recommendation'
require 'shaka/usage/publisher_attribution'

# Codex's prompt calls itself GPT-6, so agents recorded a model no host offers and later updates kept it.
class ModelNameTest < Minitest::Test
  include ProvenanceHistoryFixture

  FAMILIES = %w[GPT-6 gpt-6 gpt-6.2 gpt-6-2 gpt6 gpt-10 GPT Codex claude claude-5 claude-5-6 Opus claude-opus
                gemini gemini-4
                Gemini4 Claude5 Grok DeepSeek].push('GPT 6', 'Claude Opus', 'GPT-6 (configured) ').freeze
  MODELS = %w[gpt-6-sol gpt-6-astra gpt-6.2-sol gpt-6.3-astra gpt-5 gpt-5.4 gpt-5.6-terra gpt-5.3-codex
              codex-auto-review o5 claude-opus-5-6 claude-fable-5-2 gemini-4-neon gemini-4-neon-high grok-4.7
              deepseek-v4.1-flash
              UNKNOWN].freeze
  CHECKPOINT = { 'recommended_effort' => 'medium', 'immediate_start' => true, 'settings_available' => true }.freeze
  RECOMMENDED = '| Recommended model / effort |'

  def test_a_family_is_told_from_a_model
    FAMILIES.each { |name| assert Shaka::ModelName.family?(name), name }
    [*MODELS, nil, 6, ''].each { |name| refute Shaka::ModelName.family?(name), name.inspect }
  end

  def test_every_model_shaka_has_prices_for_passes
    rates = YAML.safe_load_file(File.expand_path('../skills/shaka/config/model-rates.yml', __dir__), aliases: true)
    names = rates.values.grep(Hash).flat_map { |provider| provider.fetch('models', {}).keys }

    refute_empty names
    assert_empty(names.select { |name| Shaka::ModelName.family?(name) })
  end

  def test_a_description_refuses_a_recommended_family_and_asks_for_the_full_id
    error = assert_raises(Shaka::Error) { publish(HEADS[0], 'recommended_model' => 'GPT-6') }

    assert_includes error.message, 'recommended_model: GPT-6 names a model family'
    assert_includes error.message, 'full model ID'
    %w[gpt-6-sol gpt-6-astra].each do |name|
      @body = ''
      assert_includes publish(HEADS[0], 'recommended_model' => name), "#{RECOMMENDED} #{name} / medium |"
    end
  end

  # A Codex session's own record names the model that ran, so refusing that name would block every publication.
  def test_only_an_active_family_the_agent_typed_is_refused
    typed = { 'identity' => {}, 'provenance' => PUBLIC_PROVENANCE.merge('active_model' => 'GPT-6') }
    error = assert_raises(Shaka::Error) { Shaka::PublisherAttribution.prepare(typed, environment: {}) }
    assert_includes error.message, 'active_model: GPT-6 names a model family'

    observed = { 'provider' => 'openai', 'model' => 'gpt-7', 'effort' => 'high' }
    unread = PUBLIC_PROVENANCE.merge('active_model' => 'UNKNOWN', 'active_effort' => 'high')
    content = typed.merge('provenance' => unread)
    prepared = Shaka::PublisherAttribution.send(:apply, content, Shaka::CodexPublisherSettings, observed)
    assert_includes publish(HEADS[0], **prepared['provenance']), '| Active model / effort | gpt-7 / high |'
  end

  def test_a_typed_writer_family_is_refused
    ['GPT-6', 'GPT-6 (configured)'].each do |model|
      writer = { 'identity' => { 'model' => model } }
      assert_raises(Shaka::Error) { Shaka::PublisherAttribution.prepare(writer, environment: {}) }
    end
    full = { 'identity' => { 'model' => 'gpt-6-sol (configured)' } }
    assert_equal full['identity'], Shaka::PublisherAttribution.prepare(full, environment: {})['identity']
  end

  def test_the_users_own_words_stay_as_requested
    rendered = publish(HEADS[0], 'requested_model' => 'GPT-6')

    assert_includes rendered, '| User-requested model / effort | GPT-6 / medium |'
  end

  def test_a_family_recorded_earlier_takes_a_correction_then_keeps_it
    record_family
    rendered = publish(HEADS[1], 'recommended_model' => 'gpt-6.2-sol', 'recommended_effort' => 'high')
    assert_includes rendered, "#{RECOMMENDED} gpt-6.2-sol / medium |"
    assert_includes history_rows(rendered).first, 'GPT-6 / medium'

    assert_includes publish(HEADS[2], 'recommended_model' => 'claude-opus-5-5'), "#{RECOMMENDED} gpt-6.2-sol / medium |"
  end

  def test_a_recorded_effort_named_like_a_family_is_kept
    publish(HEADS[0], 'recommended_effort' => 'Codex')

    assert_includes publish(HEADS[1], 'recommended_effort' => 'high'), "#{RECOMMENDED} gpt-5.6-terra / Codex |"
  end

  def test_republishing_a_recorded_family_is_refused
    record_family
    assert_raises(Shaka::Error) { publish(HEADS[1], 'recommended_model' => 'GPT-6') }
  end

  def test_the_checkpoint_pauses_for_the_full_id
    result = Shaka::Checkpoint.new(CHECKPOINT.merge('recommended_model' => 'GPT-6')).result
    assert_equal %w[pause recommendation_missing], result.values_at('status', 'reason')
    assert_includes result['action'], 'full model ID'

    %w[gpt-6-sol gpt-6-astra].each do |name|
      assert_equal 'proceed', Shaka::Checkpoint.new(CHECKPOINT.merge('recommended_model' => name)).result['status']
    end
  end

  def test_the_recommendation_command_refuses_a_family
    fields = Shaka::Recommendation::FIELDS.to_h { |field| [field, 'text'] }
    error = assert_raises(Shaka::Error) { Shaka::Recommendation.new(fields.merge('model' => 'GPT-6')).render }

    assert_includes error.message, 'full model ID'
    assert_includes Shaka::Recommendation.new(fields.merge('model' => 'gpt-6-sol')).render, 'Model: gpt-6-sol'
  end

  private

  # A description published before families were refused.
  def record_family
    publish(HEADS[0])
    recorded = '"recommended":"gpt-5.6-terra / medium"'
    assert_includes @body, recorded
    @body = @body.sub(recorded, '"recommended":"GPT-6 / medium"')
  end
end
