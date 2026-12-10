# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_prompt_file_test'
require 'shaka/local_review'
require 'shaka/review_coverage'

# Two reviewers on one CLI with different models stay two reviewers from selection to the published count.
class SameCliReviewersTest < Minitest::Test
  include ReviewPromptFileFixture

  MODELS = %w[claude-sonnet-5-5 claude-opus-5-5].freeze
  REVIEW = { 'local_review_agents' => MODELS.map { { 'cli' => 'claude', 'model' => it } },
             'local_review_count' => 2 }.freeze

  def test_two_models_on_one_cli_select_run_record_publish_and_count_apart
    with_repository(REVIEW) do |*checkout|
      fake_claude(checkout.last)
      selected = select_reviewers(*checkout.values_at(0, 1, 3))
      assert_equal MODELS.map { "claude/#{it}" }, selected

      review_each(checkout, selected) { assert_published(it, checkout[2]) }
    end
  end

  def test_a_value_without_a_model_is_its_own_reviewer
    with_repository(REVIEW) do |root, base, head, bin|
      fake_claude(bin)
      Dir.mktmpdir('shaka-same-cli-ledger') do |directory|
        output, error, status = run_review(root, base, head, bin, '--reviewer', 'claude', '--ledger',
                                           File.join(directory, 'ledger.json'))

        assert_predicate status, :success?, "#{output}\n#{error}"
        assert_equal({ 'cli' => 'claude', 'provider' => 'anthropic' }, JSON.parse(output).fetch('reviewer'))
        assert_nil trace(root).fetch('model')
      end
    end
  end

  def test_an_old_provider_and_family_value_points_to_the_cli
    with_repository(REVIEW) do |root, base, head, bin|
      output, = run_review(root, base, head, bin, '--reviewer', 'anthropic/claude')

      assert_includes JSON.parse(output).fetch('reason'), 'use claude or claude/MODEL instead of anthropic/claude'
    end
  end

  private

  # Runs each reviewer into one ledger, each launching the model its value names, and yields the ledger.
  def review_each(checkout, selected)
    Dir.mktmpdir('shaka-same-cli-ledger') do |directory|
      ledger = File.join(directory, 'ledger.json')
      assert_runs(selected.map { review(checkout, it, ledger) })
      assert_equal MODELS, @launched, 'each run launched the model its value names'
      yield JSON.parse(File.read(ledger))
    end
  end

  def select_reviewers(root, base, bin)
    output, error, status = Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => root },
                                           *COMMAND, 'reviewer', '--root', root, '--ref', base,
                                           '--implementer', 'codex')
    assert_predicate status, :success?, error
    JSON.parse(output).fetch('reviewers')
  end

  # CHECKOUT is the root, base, head, and CLI directory with_repository yields.
  def review(checkout, reviewer, ledger)
    output, error, status = run_review(*checkout, '--reviewer', reviewer, '--ledger', ledger)
    assert_predicate status, :success?, "#{output}\n#{error}"
    (@launched ||= []) << trace(checkout.first).fetch('model')
    File.unlink(File.join(checkout.first, 'trace.json'))
    JSON.parse(output)
  end

  # Each run launched its own model and closed with a line naming it; the ledger kept both rounds apart.
  def assert_runs(results)
    assert_equal(MODELS.map { { 'cli' => 'claude', 'model' => it, 'provider' => 'anthropic' } },
                 results.map { it.fetch('reviewer') })
    results.zip(MODELS).each do |result, model|
      assert_includes File.read(result.fetch('report')), "BY claude MODEL #{model} PROVIDER anthropic EFFORT"
    end
  end

  def assert_published(ledger, head)
    body = Shaka::LocalReviewLoopComment.new(ledger, subject: ->(_) { 'Subject' }).render
    marker = JSON.parse(body[/<!-- shaka:local-reviewers (\{.*\}) -->/, 1])
    reviewers = MODELS.map { { 'cli' => 'claude', 'model' => it, 'provider' => 'anthropic' } }
    assert_equal({ 'head' => head, 'reviewers' => reviewers }, marker)
    MODELS.each { assert_includes body, "claude/#{it}" }
    assert_nil Shaka::ReviewCoverage.shortfall(REVIEW, ledger.fetch('rounds').map { it.fetch('reviewer') })
  end

  def trace(root) = JSON.parse(File.read(File.join(root, 'trace.json')))

  # Answers with the closing line the prompt asks for and records the model it was launched with.
  def fake_claude(bin)
    write_executable(bin, 'claude', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      prompt = STDIN.read
      model = ARGV[ARGV.index('--model') + 1] if ARGV.include?('--model')
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ model:, args: ARGV }))
      line = prompt[/^End with exactly:\\n(.*)$/, 1].sub('<n>', '0')
      puts JSON.generate({ is_error: false, result: "no findings\\n\#{line}" })
    RUBY
  end
end
