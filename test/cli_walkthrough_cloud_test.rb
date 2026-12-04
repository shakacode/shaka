# frozen_string_literal: true

require_relative 'private_delivery_helper'

# A fake GitHub that answers as Claude Code cloud sessions do: GraphQL and the Markdown renderer
# are refused, and REST works.
module CloudWalkthroughFixture
  include PrivateDeliveryFixture

  NOTE = { 'path' => 'feature', 'from' => 'feature', 'body' => 'Start here.' }.freeze

  private

  def with_cloud
    with_trial do
      write_executable(@state, 'gh', File.read(File.join(__dir__, 'support/cloud_walkthrough_gh.rb')))
      File.write(File.join(@state, 'pull.json'), JSON.generate('head' => @ref, 'html' => '<p>Fine.</p>'))
      yield
    end
  end

  def walkthrough_file(notes: nil)
    path = super()
    data = JSON.parse(File.read(path))
    File.write(path, JSON.generate(notes ? data.merge('notes' => notes) : data))
    path
  end

  # The body of the last POST to `endpoint`, or nil when none was sent.
  def posted(endpoint)
    calls = File.readlines(File.join(@state, 'calls.jsonl')).map { |line| JSON.parse(line) }
    calls.reverse.find { |call| call[1] == endpoint && call.include?('POST') }&.last
  end
end

# Publishes a walkthrough where GitHub refuses GraphQL and its Markdown renderer: the review is
# checked while pending and submitted only once its stored rendering passes.
class CliWalkthroughCloudTest < Minitest::Test
  include CloudWalkthroughFixture

  def test_a_walkthrough_is_checked_while_pending_then_submitted
    with_cloud do
      published = invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file)

      assert_equal 'COMMENTED', published['state']
      assert_equal Shaka::WalkthroughPending::CHECKED_PENDING, published['rendering']
      created = posted('repos/owner/repo/pulls/1/reviews')
      refute created.key?('event'), 'the review must be created pending'
      assert_equal({ 'event' => 'COMMENT' }, posted('repos/owner/repo/pulls/1/reviews/7/events'))
    end
  end

  def test_notes_are_checked_with_the_pending_review
    with_cloud do
      published = invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE]))

      assert_equal 'COMMENTED', published['state']
      assert_includes posted('repos/owner/repo/pulls/1/reviews')['comments'].first['body'], 'Start here.'
    end
  end

  def test_a_stored_rendering_that_fails_a_check_deletes_the_pending_review
    with_cloud do
      alter_pull { |pull| pull['html'] = '<p>Line one\nline two.</p>' }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'The pending review was deleted; nothing was published.')

      pull = JSON.parse(File.read(File.join(@state, 'pull.json')))
      assert pull['deleted']
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_blank_stored_rendering_deletes_the_pending_review
    with_cloud do
      alter_pull { |pull| pull['html'] = ' ' }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'GitHub returned no stored rendering to check.')
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_failed_delete_names_the_pending_review
    with_cloud do
      alter_pull { |pull| pull.merge!('html' => '<p>Line one\nline two.</p>', 'delete_fails' => true) }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'Deleting pending review 7 failed')
    end
  end

  def test_a_head_that_moves_while_the_review_is_pending_deletes_it
    with_cloud do
      alter_pull { |pull| pull['moved_head'] = 'b' * 40 }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'The pending review was deleted; nothing was published.')
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_failed_submission_leaves_the_review_for_the_person_to_inspect
    with_cloud do
      alter_pull { |pull| pull['submit_fails'] = true }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'Review 7 passed its checks but may still be pending')
    end
  end
end

# Walkthrough notes in a cloud session: each is checked, and branch protection that cannot be read refuses them.
class CliWalkthroughCloudNotesTest < Minitest::Test
  include CloudWalkthroughFixture

  # Two notes with the same text in one file are each checked against their own stored note.
  def test_a_repeated_note_whose_second_copy_renders_wrong_deletes_the_review
    with_cloud do
      alter_pull { |pull| pull['note_html'] = ['<p>Start here.</p>', '<p>Start\nhere.</p>'] }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE, NOTE]),
             exit_code: 1, error: 'The pending review was deleted; nothing was published.')
    end
  end

  def test_a_protection_response_without_the_resolution_setting_refuses_notes
    with_cloud do
      alter_pull { |pull| pull['protection'] = {} }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE]),
             exit_code: 1, error: 'would not show whether main requires conversation resolution')
      assert_nil posted('repos/owner/repo/pulls/1/reviews')
    end
  end

  # Over REST only an administrator can read classic protection, so an unreadable rule keeps notes off.
  def test_unreadable_classic_protection_refuses_notes_before_anything_is_created
    with_cloud do
      alter_pull { |pull| pull['classic_unreadable'] = true }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE]),
             exit_code: 1, error: 'requires conversation resolution')
      assert_nil posted('repos/owner/repo/pulls/1/reviews')
    end
  end

  def test_classic_protection_that_requires_resolution_refuses_notes
    with_cloud do
      alter_pull { |pull| pull['protection'] = { 'required_conversation_resolution' => { 'enabled' => true } } }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE]),
             exit_code: 1, error: 'main requires conversation resolution before merging')
      assert_nil posted('repos/owner/repo/pulls/1/reviews')
    end
  end
end
