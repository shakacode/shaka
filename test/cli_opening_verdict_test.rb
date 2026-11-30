# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'tmpdir'

# Exercises the fallback command with fixed host parses and no reviewer or GitHub call.
class CliOpeningVerdictTest < Minitest::Test
  INCLUDED_PROSE = '--with-prose'
  SENTENCE = {
    character: 'A pull request', reader_facing: true, character_can_act: true, action: 'keeps',
    object: 'its open decisions', hidden_actions: ['deciding'], internal_terms: []
  }.freeze

  def test_applies_all_three_first_sentence_rules_to_host_parses
    cases = [
      [SENTENCE.merge(reader_facing: false), 'is not something a maintainer cares about'],
      [SENTENCE.merge(character_can_act: false), 'an action it cannot perform'],
      [SENTENCE, 'states a condition']
    ]
    cases.each do |sentence, expected|
      verdict = check(sentences: [sentence])
      assert_equal 'flagged', verdict.fetch('status')
      assert_includes verdict.fetch('reason'), expected
    end
  end

  def test_requires_and_uses_terms_for_description_parses
    report = { sentences: [SENTENCE.merge(action: 'now keeps')] }

    assert_equal 'passed', check(**report).fetch('status')
    assert_equal 'not_checked', check(INCLUDED_PROSE, **report).fetch('status')

    terms = [{ term: 'that head', where: 'Why', plain_wording: 'that commit' }]
    verdict = check(INCLUDED_PROSE, **report, unclear_terms: terms)
    assert_equal 'flagged', verdict.fetch('status')
    assert verdict.fetch('terms_only')
    assert_includes verdict.fetch('reason'), 'that commit'
  end

  def test_bad_parse_data_stays_advisory
    ["\xff".b, '{', ' ' * 20_001, ''].each do |input|
      assert_equal 'not_checked', evaluate(input).fetch('status')
    end
  end

  def test_an_escaped_lone_surrogate_stays_advisory
    input = JSON.generate(sentences: [SENTENCE]).sub('its open decisions') { '\uDC00' }
    assert_equal 'not_checked', evaluate(input).fetch('status')
  end

  private

  def check(*flags, **report) = evaluate(JSON.generate(report), *flags)

  def evaluate(input, *flags)
    Dir.mktmpdir do |directory|
      options = { chdir: directory, stdin_data: input, binmode: true }
      output, error, status = Open3.capture3(*SHAKA_COMMAND, 'opening-verdict', *flags, **options)
      assert_predicate status, :success?, error
      JSON.parse(output)
    end
  end
end
