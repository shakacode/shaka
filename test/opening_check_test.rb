# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require_relative '../skills/shaka/lib/shaka/opening_check'
require_relative 'opening_check_test_helpers'

class OpeningCheckTest < Minitest::Test
  include OpeningCheckTestHelpers

  COMMAND_FIRST = '`shaka merge` now stops before submitting a PR that has no local-review attestation ' \
                  'covering its head.'
  OUTCOME_FIRST = 'Pull requests for Linear and other tracker issues now link to their issue.'
  PERSON_VERB = 'A repository can now name the providers whose reviewers read every commit, and see on the PR ' \
                'when one could not.'
  READER_GETS = 'Reviewers now get inline notes on the walkthrough of any change to three or more files.'

  def test_flags_a_first_sentence_led_by_a_command
    with_claude(parse('shaka merge', false)) do |root, trace|
      result = check(COMMAND_FIRST, root:)
      assert_equal 'flagged', result.fetch('status'), result.inspect
      assert_includes result.fetch('reason'), '"shaka merge"'
      assert_equal 'shaka merge', result.dig('parse', 0, 'character')
      assert_invoked_outside(root, trace, COMMAND_FIRST)
    end
  end

  def test_passes_a_first_sentence_led_by_what_the_reader_sees
    with_claude(parse('Pull requests', true)) do |root, _trace|
      assert_equal 'passed', check(OUTCOME_FIRST, root:).fetch('status')
    end
  end

  def test_flags_a_thing_given_a_persons_verb
    with_claude(parse('A repository', true, character_can_act: false, action: 'can name and see')) do |root, _trace|
      result = check(PERSON_VERB, root:)
      assert_equal 'flagged', result.fetch('status'), result.inspect
      assert_includes result.fetch('reason'), '"A repository"'
      assert_includes result.fetch('reason'), '"can name and see"'
    end
  end

  def test_passes_a_person_who_receives_the_change
    with_claude(parse('Reviewers', true, action: 'get')) do |root, _trace|
      assert_equal 'passed', check(READER_GETS, root:).fetch('status')
    end
  end

  def test_a_parse_without_character_can_act_is_not_checked
    output = parse('A repository', true)
    output[:sentences].first.delete(:character_can_act)
    with_claude(output) do |root, _trace|
      assert_equal 'not_checked', check(PERSON_VERB, root:).fetch('status')
    end
  end

  def test_sends_only_the_opening_paragraph
    with_claude(parse('Pull requests', true)) do |root, trace|
      check("#{OUTCOME_FIRST}\n\nA later paragraph about `shaka claim`.", root:)
      refute_includes JSON.parse(File.read(trace)).fetch('prompt'), 'later paragraph'
    end
  end

  def test_checkout_root_covers_the_whole_repository_from_a_subdirectory
    Dir.mktmpdir do |dir|
      system('git', 'init', '-q', dir, exception: true)
      Dir.mkdir(File.join(dir, 'docs'))
      assert_equal File.realpath(dir), Shaka::OpeningCheckout.root(File.join(dir, 'docs'))
    end
  end

  def test_unknown_checkout_root_skips_the_cli
    with_claude(parse('shaka merge', false)) do |_root, trace|
      assert_nil Shaka::OpeningCheckout.root(Dir.mktmpdir)
      result = Shaka::OpeningCheck.new(summary: COMMAND_FIRST, candidate_root: nil,
                                       reviewer: 'anthropic/claude').call
      assert_equal 'not_checked', result.fetch('status')
      refute_path_exists trace
    end
  end

  def test_host_check_works_without_a_checkout_root
    result = Shaka::OpeningCheck.new(summary: COMMAND_FIRST, candidate_root: nil).call
    assert_equal 'host_check', result.fetch('status')
    assert_includes result.fetch('prompt'), COMMAND_FIRST
  end

  def test_missing_cli_is_not_checked
    Dir.mktmpdir do |root|
      with_path(File.join(root, 'empty-bin')) do
        result = check(COMMAND_FIRST, root:)
        assert_equal 'not_checked', result.fetch('status')
        assert_includes result.fetch('reason'), 'claude is not on PATH'
      end
    end
  end

  def test_failed_or_malformed_runs_are_not_checked
    ['exit 3', 'puts "not json"', 'puts JSON.generate(is_error: true)',
     'puts JSON.generate(result: JSON.generate(sentences: [{ character: "x" }]))'].each do |body|
      with_claude(nil, body:) do |root, _trace|
        assert_equal 'not_checked', check(COMMAND_FIRST, root:).fetch('status'), body
      end
    end
  end

  def test_provider_cannot_supply_a_not_checked_control_result
    with_claude({ status: 'not_checked' }) do |root, _trace|
      result = check(COMMAND_FIRST, root:)
      assert_equal 'not_checked', result.fetch('status')
      assert_includes result.fetch('reason'), 'no usable parse'
      assert_includes result.fetch('prompt'), COMMAND_FIRST
    end
  end

  def test_a_cli_inside_the_checkout_is_not_run
    with_claude(parse('shaka merge', false)) do |_root, trace, bin|
      assert_equal 'not_checked', check(COMMAND_FIRST, root: bin).fetch('status')
      refute_path_exists trace
    end
  end
end

class OpeningCheckCacheTest < Minitest::Test
  include OpeningCheckTestHelpers

  COMMAND_FIRST = OpeningCheckTest::COMMAND_FIRST
  OUTCOME_FIRST = OpeningCheckTest::OUTCOME_FIRST

  def test_reuses_only_a_successful_verdict
    with_claude(parse('shaka merge', false)) do |root, trace|
      first = check(COMMAND_FIRST, root:)
      File.unlink(trace)
      result = check(COMMAND_FIRST, root:)
      assert_equal 'flagged', result.fetch('status'), result.inspect
      assert_equal first.fetch('reason'), result.fetch('reason')
      assert_includes result.fetch('prompt'), COMMAND_FIRST
      refute_path_exists trace
    end
  end

  def test_a_legacy_flag_without_a_reason_is_checked_again
    with_claude(parse('shaka merge', false)) do |root, trace|
      first = check(COMMAND_FIRST, root:)
      cache_entry = Dir[File.join(File.dirname(root), 'cache', '*')].fetch(0)
      File.write(cache_entry, 'flagged')
      File.unlink(trace)

      assert_equal first.fetch('reason'), check(COMMAND_FIRST, root:).fetch('reason')
      assert_path_exists trace
    end
  end

  def test_retries_an_opening_after_the_cli_recovers
    with_claude(nil, body: 'exit 3') do |root, trace, bin|
      assert_equal 'not_checked', check(COMMAND_FIRST, root:).fetch('status')
      output = JSON.generate(is_error: false, result: JSON.generate(parse('shaka merge', false)))
      write_claude(bin, trace, "puts #{output.inspect}")
      assert_equal 'flagged', check(COMMAND_FIRST, root:).fetch('status')
    end
  end

  def test_changed_opening_bypasses_the_cache
    with_claude(parse('shaka merge', false)) do |root, _trace|
      assert_equal 'flagged', check("#{COMMAND_FIRST} It also reports the reason.", root:).fetch('status')
      assert_equal 'flagged', check(COMMAND_FIRST, root:).fetch('status')
    end
  end

  def test_changed_effort_bypasses_the_cache
    with_claude(parse('Pull requests', true)) do |root, trace|
      assert_equal 'passed', check(OUTCOME_FIRST, root:, effort: 'low').fetch('status')
      File.unlink(trace)
      assert_equal 'passed', check(OUTCOME_FIRST, root:, effort: 'high').fetch('status')
      arguments = JSON.parse(File.read(trace)).fetch('args')
      assert_equal 'high', arguments[arguments.index('--effort') + 1]
    end
  end
end
