# frozen_string_literal: true

require_relative 'update_check_support'

class UpdateCheckReleaseTest < Minitest::Test
  include UpdateCheckSupport

  def test_new_stable_release_offers_a_switch_from_the_registered_repository
    fork = SOURCE.merge('repository' => 'git@github.com:owner/fork.git')
    result = release('1.0.0', 'v1.1.0', source: fork)
    assert_equal 'available', result.fetch('status')
    assert_includes @calls.fetch(1).first, 'repos/owner/fork/releases/latest'
    guidance = result.fetch('guidance')
    %w[owner/fork 1.0.0 1.1.0 --take-over].each { |part| assert_includes guidance, part }
    refute_includes guidance, 'install --update'
  end

  def test_version_order_including_backports_and_prerelease_pins
    assert_equal 'current', release('1.1.0', 'v1.1.0')['status']
    assert_equal 'current', release('1.10.0', 'v1.9.1')['status']
    assert_equal 'available', release('1.9.1', 'v1.10.0')['status']
    assert_equal 'available', release('1.1.0.pre.1', 'v1.1.0')['status']
  end

  def test_only_published_stable_version_tags_are_offered
    [{ draft: true }, { prerelease: true }, { tag_name: 'v2.0.0-rc.1' }, { tag_name: 'v2.0.0.pre.1' },
     { tag_name: nil }].each do |fields|
      assert_equal 'unknown', release('1.0.0', 'v2.0.0', fields)['status'], fields.inspect
    end
    result = check(nil, branch: 'refs/tags/v1.0.0', github: ['', 'offline', false])
    assert_equal %w[unknown request_failed], result.values_at('status', 'reason')
  end

  def test_moved_pin_and_unsupported_origin_stay_offline
    assert_equal 'drift', release('1.0.0', 'v1.1.0', head: PULLED)['status']
    assert_equal(['git'], @calls.map { |argv, _| argv.first })
    result = release('1.0.0', 'v1.1.0', source: SOURCE.merge('repository' => 'https://github.com/owner/..'))
    assert_equal 'unsupported_source', result['reason']
    assert_empty @calls
  end

  private

  def release(pin, tag, fields = {}, **)
    response = { tag_name: tag, prerelease: false, draft: false }.merge(fields)
    check(nil, branch: "refs/tags/v#{pin}", github: [JSON.generate(response), '', true], **)
  end
end
