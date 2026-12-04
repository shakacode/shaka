# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/release_publish_fixture'

# A candidate release publishes the commit its vVERSION.rc.N tag names, after main has moved on.
class ReleasePublishCandidateTest < Minitest::Test
  include ReleasePublishFixture

  def setup
    super
    @approval = write_approval('1.2.0', 'candidate' => 'v1.2.0.rc.1')
  end

  def test_publishes_the_tagged_candidate_after_main_moved
    push_annotated_tag(name: 'v1.2.0.rc.1')
    advance_main
    assert_equal %i[push_tag push_gem create_release], publish
    assert_equal @commit, remote_tag
  end

  def test_refuses_a_missing_or_moved_candidate_tag
    advance_main
    assert_refused 'remote candidate tag v1.2.0.rc.1 is missing or not annotated'
    push_annotated_tag(name: 'v1.2.0.rc.1')
    assert_refused 'names'
    assert_empty Dir.children(@state)
  end

  def test_refuses_a_candidate_that_main_does_not_contain
    git('checkout', '-q', '-b', 'side')
    advance_main_on_side_branch
    @commit = git('rev-parse', 'HEAD').strip
    @approval = write_approval('1.2.0', 'candidate' => 'v1.2.0.rc.1')
    push_annotated_tag(name: 'v1.2.0.rc.1')
    assert_refused 'is not on remote main'
  end

  def test_refuses_a_candidate_for_another_version
    @approval = write_approval('1.2.0', 'candidate' => 'v1.3.0.rc.1')
    assert_refused 'candidate v1.3.0.rc.1 does not match version 1.2.0'
  end

  private

  def advance_main_on_side_branch
    File.write(File.join(@root, 'README.md'), "side\n")
    commit('Side')
  end
end
