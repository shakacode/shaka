# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'opening_check_test_helpers'
require_relative '../skills/shaka/lib/shaka/opening_check'

class OpeningCacheTrustTest < Minitest::Test
  include OpeningCheckTestHelpers

  def test_home_inside_checkout_cannot_supply_or_store_a_cached_verdict
    with_claude(parse('shaka merge', false)) do |root, trace|
      with_home(root) do
        assert_equal 'flagged', run_check(root).fetch('status')
        File.unlink(trace)
        assert_equal 'flagged', run_check(root).fetch('status')
        assert_path_exists trace
        refute_path_exists File.join(root, '.cache')
      end
    end
  end

  def test_cached_flagged_result_keeps_the_fallback_prompt
    with_claude(parse('shaka merge', false)) do |root, _trace|
      opening = '`shaka merge` checks the head.'
      assert_equal 'flagged', check(opening, root:).fetch('status')
      cached = check(opening, root:)
      assert_equal 'flagged', cached.fetch('status')
      refute cached.key?('parse')
      assert_includes cached.fetch('prompt'), opening
    end
  end

  def test_an_escaped_lone_surrogate_in_a_reviewer_parse_is_not_cached
    opening = 'Reviewers now see a reason.'
    input = JSON.generate(parse('Reviewers', true)).sub('something') { '\uDC00' }
    response = JSON.generate(is_error: false, result: input)
    with_claude(nil, body: "puts #{response.inspect}") do |root, trace|
      assert_equal 'not_checked', check(opening, root:).fetch('status')
      File.unlink(trace)
      assert_equal 'not_checked', check(opening, root:).fetch('status')
      assert_path_exists trace
    end
  end

  def test_a_cached_flag_with_invalid_unicode_is_checked_again
    with_claude(parse('shaka merge', false)) do |root, _trace|
      opening = '`shaka merge` checks the head.'
      first = check(opening, root:)
      entry = Dir[File.join(File.dirname(root), 'cache', '*')].fetch(0)
      ['\uDC00', "\xff".b].each do |reason|
        File.binwrite(entry, %({"status":"flagged","reason":"#{reason}","terms_only":false}))
        assert_equal first.fetch('reason'), check(opening, root:).fetch('reason')
      end
    end
  end

  private

  def run_check(root)
    Shaka::OpeningCheck.new(summary: '`shaka merge` checks the head.', candidate_root: root,
                            reviewer: 'anthropic/claude').call
  end

  def with_home(root)
    original = Dir.method(:home)
    Dir.define_singleton_method(:home) { root }
    yield
  ensure
    Dir.define_singleton_method(:home, original)
  end
end
