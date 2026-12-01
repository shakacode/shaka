# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_ownership_fixture'

# Releasing an unfinished PR, picking it up, and what the previous owner's chat reads afterward.
class BranchHeadHandoverTest < Minitest::Test
  include BranchHeadOwnershipFixture

  def test_pickup_needs_a_release_or_a_maintainer_override
    assert_raises(Shaka::Error) { pickup('newtag') }
    assert_empty @github.comments
    assert_raises(Shaka::Error) { pickup('newtag', override: true) }
    assert_empty @github.comments, 'a writer is refused before posting'
    assert_equal 'picked_up', pickup('newtag', as: 'maint', override: true)['state']
  end

  # Through the command, over REST: a check run that has not completed counts as pending, whatever its status.
  def test_release_reports_head_checks_remaining_and_unpushed_work
    @github.checks = [{ 'conclusion' => 'success', 'state' => 'completed' },
                      { 'conclusion' => 'failure', 'state' => 'completed' },
                      { 'conclusion' => nil, 'state' => 'waiting' }, { 'conclusion' => nil, 'state' => 'requested' }]
    @github.login = 'owner'

    assert_equal 2, command('release', 'origtag', unpushed: '1 commit on the laptop')
    [HEAD, '1 passed, 1 failed, 2 pending', 'Write the docs', '1 commit on the laptop',
     'owner `origtag`'].each do |text|
      assert_includes last_comment, text
    end
  end

  def test_a_hand_over_pauses_the_previous_chat_and_survives_a_retry
    release('origtag')

    assert_equal 'released', status('origtag')
    picked_up = pickup('newtag')
    assert_equal 'taken_over', status('origtag')
    result = Shaka::BranchHead::HandoverCommand.status(ownership, 'newtag')
    assert_equal ['holds', 'newtag', picked_up.fetch('pickup')], result.values_at('state', 'owner', 'decided_by')
    assert_no_new_comment { assert_equal 'picked_up', pickup('newtag')['state'] }
  end

  # Both read the PR as released before either posts; the comment GitHub stores first wins.
  def test_simultaneous_pickups_yield_one_owner
    release('origtag')
    @github.before_post = -> { pickup('rival', as: 'other') }

    assert_equal %w[lost rival], pickup('newtag').values_at('state', 'owner')
    assert_includes last_comment, 'did not take effect'
    refute_includes last_comment, 'shaka:ownership', 'a voided comment can never count later'
    assert_equal %w[taken_over holds], [status('newtag'), status('rival')]
  end

  # A second release made against the original owner lands after the PR changed hands, and changes nothing.
  def test_a_stale_release_does_not_revoke_a_pickup
    @github.before_post = lambda do
      release('origtag')
      pickup('newtag')
      @github.login = 'owner'
    end

    assert_raises(Shaka::Error) { release('origtag') }
    assert_equal 'holds', status('newtag')
  end

  def test_only_writers_count_and_only_the_owner_or_a_maintainer_releases
    assert_raises(Shaka::Error) { release('origtag', as: 'visitor') }
    assert_equal 'holds', status('origtag')
    release('origtag')
    pickup('newtag')

    assert_raises(Shaka::Error) { release('origtag') }
    release('maint', as: 'maint', maintainer: true)

    assert_includes last_comment, 'UNKNOWN'
  end

  # A marked comment from an outsider is ignored without a role lookup, so posting many costs the owner nothing.
  def test_an_outsider_pickup_is_ignored_without_a_role_lookup
    release('origtag')
    @github.role_lookups.clear

    assert_equal 'lost', pickup('stranger', as: 'outsider')['state']
    assert_equal 'released', status('origtag')
    refute_includes @github.role_lookups, 'outsider'
  end

  # A maintainer can override a PR another chat already picked up.
  def test_an_override_replaces_a_held_pickup
    release('origtag')
    pickup('newtag')

    assert_equal 'picked_up', pickup('maintag', as: 'maint', override: true)['state']
    assert_equal %w[taken_over holds], [status('newtag'), status('maintag')]
  end

  # A monitor wakes the old chat after the hand-over; its status check exits 2 with taken_over.
  def test_a_late_wake_reads_taken_over
    release('origtag')
    pickup('newtag')
    output, = capture_io do
      assert_equal 2, Shaka::BranchHead::HandoverCommand.run(%w[status --pr base/repo#7 --owner-tag origtag])
    end

    assert_equal 'taken_over', JSON.parse(output)['state']
  end

  # A gh committed in the checkout the command runs from is never chosen, and gh runs from outside it.
  def test_gh_comes_from_outside_the_invoking_checkout
    Dir.mktmpdir do |dir|
      checkout, outside = fake_gh_directories(File.realpath(dir))
      cli, directory = Dir.chdir(checkout) { with_path("#{checkout}/bin:#{outside}") { @original_cli.call } }

      assert_equal File.join(outside, 'gh'), cli.last
      refute directory.start_with?(File.realpath(dir))
    end
  end
end

# Distinguish an empty handover history from a broken one before allowing work to proceed.
class BranchHeadHandoverHistoryTest < Minitest::Test
  include BranchHeadOwnershipFixture

  def test_empty_history_cannot_corroborate_a_pickup
    result = Shaka::BranchHead::HandoverCommand.status(ownership, 'oldtag')

    assert_equal ['holds', nil, nil], result.values_at('state', 'owner', 'decided_by')
  end

  def test_revoked_writer_leaves_a_trusted_pickup_without_its_release
    release('origtag')
    picked_up = pickup('newtag')
    @github.revoke_write('owner')

    assert_orphaned_pickup_pauses(picked_up.fetch('pickup'))
  end

  def test_deleted_release_leaves_a_trusted_pickup_without_its_release
    release('origtag')
    picked_up = pickup('newtag')
    @github.comments.shift

    assert_orphaned_pickup_pauses(picked_up.fetch('pickup'))
  end

  private

  def assert_orphaned_pickup_pauses(pickup_url)
    %w[origtag newtag rival].each { |tag| assert_status_pauses(tag, pickup_url) }
    assert_no_new_comment do
      assert_raises(Shaka::Error) { release('newtag', as: 'teammate') }
      assert_raises(Shaka::Error) { pickup('maintag', as: 'maint', override: true) }
    end
  end

  def assert_status_pauses(tag, pickup_url)
    output, error = capture_io do
      assert_equal 1, Shaka::BranchHead::HandoverCommand.run(['status', '--pr', 'base/repo#7', '--owner-tag', tag])
    end
    assert_empty output
    assert_includes error, pickup_url
    assert_includes error, 'predecessor 1'
  end
end
