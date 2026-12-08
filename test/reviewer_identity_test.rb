# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/reviewer_selection'
require 'shaka/doctor/reviewer_probe_selection'
require 'shaka/repository_config/post_implementation_schema'

# Parsing the CLI[/MODEL][#EFFORT] identities the commands accept.
class ReviewerIdentityTest < Minitest::Test
  # partition keeps trailing empties, so a stray separator refuses.
  def test_rejects_an_identity_with_a_stray_separator
    ['codex/', 'codex#', '/model', '#effort'].each do |text|
      error = assert_raises(Shaka::Error) { Shaka::ReviewerSelection.parse(text) }

      assert_includes error.message, 'CLI[/MODEL][#EFFORT]'
    end
  end

  def test_accepts_a_bare_cli
    assert_equal({ 'cli' => 'codex' }, Shaka::ReviewerSelection.parse('codex'))
  end

  def test_accepts_a_full_identity
    assert_equal({ 'cli' => 'claude', 'model' => 'claude-sonnet-5-5', 'effort' => 'medium' },
                 Shaka::ReviewerSelection.parse('claude/claude-sonnet-5-5#medium'))
  end

  def test_a_full_identity_selects_its_entry_before_a_cli_default
    default = { 'cli' => 'codex' }
    specific = default.merge('model' => 'gpt-6-sol', 'effort' => 'high')

    assert_equal specific, Shaka::ReviewerSelection.configured_entry([default, specific], 'Codex/gpt-6-sol#high')
  end

  def test_qualified_startup_probe_does_not_use_a_bare_fallback
    entries = [{ 'cli' => 'codex' }]
    error = assert_raises(Shaka::Error) do
      Shaka::Doctor::ReviewerProbeSelection.select(entries, ['codex/Model-A#high'])
    end

    assert_includes error.message, 'Probe reviewers not configured'
  end

  def test_excluding_a_configured_identity_keeps_its_bare_sibling_available
    default = { 'cli' => 'codex' }
    preset = default.merge('model' => 'gpt-6-sol', 'effort' => 'high')
    selected = Shaka::ReviewerSelection.new(reviewers: [default, preset],
                                            implementers: [{ 'cli' => 'claude' }], unavailable: [preset]).call

    assert_equal ['codex'], selected.fetch('reviewers')
    selector = Shaka::ReviewerSelection.new(reviewers: [default, preset],
                                            implementers: [{ 'cli' => 'claude' }], unavailable: [preset])
    filtered = selector.call(eligible: [default])
    assert_equal ['codex'], filtered.fetch('reviewers')
  end

  def test_excluding_a_model_route_keeps_a_case_distinct_route_available
    entries = %w[Route route].map { |model| { 'cli' => 'codex', 'model' => model, 'effort' => 'high' } }
    selector = Shaka::ReviewerSelection.new(reviewers: entries, implementers: [{ 'cli' => 'claude' }],
                                            unavailable: [entries.first])

    assert_equal ['codex/route#high'], selector.call.fetch('reviewers')
  end

  def test_checkpoint_settings_precedence_for_full_identities
    schema = Shaka::RepositoryConfig::PostImplementationSchema
    settings = { 'reviewer' => 'codex/other-model#low', 'model' => 'chosen-model', 'effort' => 'high' }
    task = { 'reviewer' => 'codex/task-model#medium', 'effort' => 'xhigh' }

    assert_equal %w[chosen-model high], schema.effective(settings).values_at('model', 'effort')
    assert_equal %w[task-model xhigh], schema.effective(settings, task).values_at('model', 'effort')
  end

  def test_strips_padding_around_each_part
    assert_equal({ 'cli' => 'codex', 'model' => 'gpt' }, Shaka::ReviewerSelection.parse(' codex / gpt '))
  end

  def test_rejects_an_identity_with_embedded_control_whitespace
    ["codex/g\npt", "codex/g\rpt", "codex/g\tpt"].each do |text|
      error = assert_raises(Shaka::Error) { Shaka::ReviewerSelection.parse(text) }

      assert_includes error.message, 'CLI[/MODEL][#EFFORT]'
    end
  end

  def test_refuses_a_model_that_holds_the_effort_separator
    error = assert_raises(Shaka::Error) { Shaka::ReviewerSelection.parse('codex/a#b#c') }

    assert_includes error.message, 'CLI[/MODEL][#EFFORT]'
  end

  def test_seam_model_validation_uses_the_identity_grammar
    schema = Shaka::RepositoryConfig::ReviewSchema
    error = assert_raises(Shaka::Error) { schema.model_name!('route/', 'review.local_review_agents[0].model') }

    assert_includes error.message, 'review.local_review_agents[0].model must have nonempty slash-separated'
    schema.model_name!('route/model', 'review.local_review_agents[0].model')
    assert_equal 'route/model', Shaka::ReviewerIdentity.parse('codex/route/model').fetch('model')
  end
end

# Identity parsing, rendering, and company derivation behind selection.
class ReviewerIdentityUnitTest < Minitest::Test
  S = Shaka::ReviewerSelection
  def test_parses_cli_model_and_effort
    assert_equal({ 'cli' => 'codex' }, S.parse('codex'))
    assert_equal({ 'cli' => 'claude', 'model' => 'claude-sonnet-5-5', 'effort' => 'medium' },
                 Shaka::ReviewerSelection.parse('claude/claude-sonnet-5-5#medium'))
    assert_equal({ 'cli' => 'openrouter', 'model' => 'deepseek/deepseek-v4.1-flash' },
                 Shaka::ReviewerSelection.parse('openrouter/deepseek/deepseek-v4.1-flash'))
  end

  def test_refuses_malformed_identities
    ['codex/', 'codex#', '/model', '#effort', 'code x', 'cli/mod#el#eff'].each do |text|
      error = assert_raises(Shaka::Error) { Shaka::ReviewerSelection.parse(text) }

      assert_includes error.message, 'Reviewer identity must be CLI[/MODEL][#EFFORT]'
    end
  end

  def test_renders_identities_as_cli_model_effort
    assert_equal 'codex', S.identity('cli' => 'codex')
    assert_equal 'claude/m#high', S.identity('cli' => 'claude', 'model' => 'm',
                                             'effort' => 'high')
    assert_equal 'codex/gpt#high', S.normalize('Codex/GPT#High')
  end

  def test_derives_the_provider_from_the_cli_or_model
    assert_equal 'openai', S.company_of('codex/gpt#high')
    assert_equal 'deepseek', S.company_of('openrouter/deepseek/deepseek-v4.1-flash#low')
    assert_equal 'anthropic', S.company_of('opencode/anthropic/claude-fable-5#high')
    assert_equal 'anthropic', S.company_of('claude')
    assert_equal 'google', S.company_of('agy/gemini-4-neon#medium')
    assert_equal 'google', S.company_of('gemini/gemini-4-neon#medium')
  end
end
