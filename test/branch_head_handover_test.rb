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
    assert_equal 'picked_up', pickup('newtag')['state']
    assert_equal %w[taken_over holds], [status('origtag'), status('newtag')]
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

  private

  # A checkout and a directory outside it, each holding an executable gh.
  def fake_gh_directories(dir)
    checkout, outside = %w[checkout outside].map { |name| File.join(dir, name) }
    FileUtils.mkdir_p([File.join(checkout, '.git'), File.join(checkout, 'bin'), outside])
    [File.join(checkout, 'bin'), outside].each { |bin| File.write(File.join(bin, 'gh'), '', perm: 0o755) }
    [checkout, outside]
  end

  def with_path(path)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = original
  end

  def command(operation, tag, **extra)
    content = { 'identity' => IDENTITY, 'owner_tag' => tag, 'remaining' => 'Write the docs' }
    Tempfile.create(%w[content .json]) do |file|
      file.write(JSON.generate(content.merge(extra.transform_keys(&:to_s))))
      file.close
      capture_io { @exit = Shaka::BranchHead::HandoverCommand.run([operation, '--pr', 'base/repo#7', '--content-file', file.path]) }
    end
    @exit
  end
end
