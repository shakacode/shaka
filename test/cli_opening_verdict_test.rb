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

  private

  def check(*flags, **report)
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'host parse.json')
      File.write(path, JSON.generate(report))
      output, error, status = Open3.capture3(*SHAKA_COMMAND, 'opening-verdict', path, *flags, chdir: directory)
      assert_predicate status, :success?, error
      JSON.parse(output)
    end
  end
end
