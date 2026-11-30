# frozen_string_literal: true

require_relative 'comments_fixture'

class CommentsMergedTest < Minitest::Test
  include CommentsFixture

  def test_merged_mode_screens_bodies_and_keeps_the_verified_head
    writer = comment(id: 1, author: 'maintainer', body: 'Published review finding')
    outsider = comment(id: 2, author: 'outside', body: 'Withheld body')
    github = merged_client(issue: [writer, outsider], permissions: [permission('maintainer', 'write'),
                                                                    permission('outside', 'read')])

    result = comments_reader(github).call(expected_head: HEAD, merged: true)

    assert_equal HEAD, result['head']
    assert_equal [writer['body']], bodies(result, 'issue_comments')
    refute_includes JSON.generate(result), outsider['body']
  end

  def test_merged_read_keeps_only_submitted_reviews_and_their_inline_comments
    result = comments_reader(merged_review_client).call(expected_head: HEAD, merged: true)

    assert_equal ['Published review'], bodies(result, 'review_summaries')
    assert_equal ['Published inline note'], bodies(result, 'inline_comments')
    assert_empty result.fetch('review_threads')
    refute result.fetch('inline_comments').first.key?('thread_id')
  end

  def test_default_read_still_refuses_a_merged_pr
    github = client(snapshot_response(state: 'MERGED'))

    assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: HEAD) }
    assert_equal 1, @calls.length
  end

  def test_merged_read_refuses_open_and_closed_unmerged_prs_before_reading_comments
    %w[OPEN CLOSED].each do |state|
      github = client(snapshot_response(state:))

      assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: HEAD, merged: true) }
      assert_equal 1, @calls.length
    end
  end

  def test_merged_read_refuses_a_moved_head_on_readback
    github = merged_client(latest: snapshot_response(state: 'MERGED', head: 'c' * 40))
    cached_snapshot = {}
    github.define_singleton_method(:snapshot) { cached_snapshot.replace(super()) }

    assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: HEAD, merged: true) }
    assert_equal 6, @calls.length
  end

  def test_merged_read_pins_the_head_before_fetching_comments
    github = merged_client(latest: snapshot_response(state: 'MERGED', head: 'c' * 40))
    cached_snapshot = {}
    github.define_singleton_method(:snapshot) { cached_snapshot.replace(super()) }
    github.define_singleton_method(:api_list) do |path|
      cached_snapshot['headRefOid'] = 'c' * 40
      super(path)
    end

    assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: HEAD, merged: true) }
    assert_equal 6, @calls.length
  end

  def test_merged_read_refuses_a_different_state_on_readback
    github = merged_client(latest: snapshot_response)

    assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: HEAD, merged: true) }
    assert_equal 6, @calls.length
  end

  def test_merged_mode_requires_a_pr_and_a_full_expected_head
    github = client

    assert_raises(Shaka::Error) { comments_reader(github).call(issue_only: true, merged: true) }
    assert_raises(Shaka::Error) { comments_reader(github).call(expected_head: 'abc', merged: true) }
    assert_empty @calls
  end

  private

  def merged_review_client
    published = comment(id: 10, author: 'maintainer', body: 'Published review')
                .merge('state' => 'COMMENTED', 'submitted_at' => '2026-11-28T12:00:00Z')
    draft = comment(id: 11, author: 'maintainer', body: 'Draft review').merge('state' => 'PENDING')
    notes = [review_note(20, 10, 'Published inline note'), review_note(21, 11, 'Draft inline note'),
             review_note(22, 12, 'Inline note with an unverified parent')]
    merged_client(reviews: [published, draft], inline: notes, permissions: [permission('maintainer', 'write')])
  end

  def review_note(id, review_id, body)
    comment(id:, author: 'maintainer', body:).merge('pull_request_review_id' => review_id)
  end

  def merged_client(issue: [], reviews: [], inline: [], permissions: [], latest: snapshot_response(state: 'MERGED'))
    client(snapshot_response(state: 'MERGED'), repository_response('public'),
           *comment_responses(issue, reviews, inline), *permissions, latest,
           repository_response('public'))
  end
end
