# frozen_string_literal: true

require_relative 'stalls_helper'

# The review-thread read keeps every page it got, and tells a full last page from more beyond it.
class StallsReaderTest < Minitest::Test
  include StallsHelper

  Status = Struct.new(:success?)
  OLD = { 'body' => 'Looks fine.', 'created_at' => '2026-12-07T02:00:00Z', 'updated_at' => '2026-12-07T02:00:00Z',
          'author_association' => 'OWNER', 'user' => { 'login' => 'justin808', 'type' => 'User' } }.freeze
  REPLY = OLD.merge('body' => "<!-- shaka:reply:fix-1 -->\nFixed.", 'created_at' => '2026-12-09T01:30:00Z',
                    'updated_at' => '2026-12-09T01:30:00Z').freeze

  # A reply on page one still counts when page two fails, so the PR is not reported stalled.
  def test_a_failed_later_page_keeps_the_pages_already_read
    read = reader(1 => [REPLY] + Array.new(99, OLD), 2 => :fail).with_review_comments(pull)

    assert read['reviewsIncomplete']
    assert_empty numbers(scan([read]))
  end

  def test_exactly_two_thousand_review_comments_is_a_complete_read
    pages = (1..20).to_h { [it, Array.new(100, OLD)] }.merge(21 => [])
    read = reader(pages).with_review_comments(pull)

    assert_nil read['reviewsIncomplete']
    assert_equal 2000, read.dig('comments', 'nodes').size
  end

  def test_more_than_two_thousand_review_comments_is_incomplete
    pages = (1..21).to_h { [it, Array.new(100, OLD)] }

    assert reader(pages).with_review_comments(pull)['reviewsIncomplete']
  end

  # A walkthrough is a review with a body and maybe no inline comments; a recent one counts as activity.
  def test_a_recent_walkthrough_review_counts_as_activity
    walkthrough = { 'body' => "🤖 Claude Code · Anthropic · claude-opus-5-5 · medium\n\nWalkthrough.",
                    'submittedAt' => '2026-12-09T01:30:00Z', 'lastEditedAt' => nil, 'authorAssociation' => 'OWNER',
                    'author' => { '__typename' => 'User', 'login' => 'justin808' } }
    bot = walkthrough.merge('body' => "<!-- shaka:x -->\nBot.", 'author' => { '__typename' => 'Bot', 'login' => 'ci' })

    assert_empty numbers(scan([reviewed(walkthrough)]))
    assert_equal [1528], numbers(scan([reviewed(bot)]))
  end

  private

  def reviewed(review) = reader(1 => []).with_review_comments(pull.merge('reviews' => { 'nodes' => [review] }))

  # Serves each requested review page from `pages`; :fail answers with an HTTP error.
  def reader(pages)
    runner = lambda do |argv, _input|
      batch = pages.fetch(argv[2][/page=(\d+)\z/, 1].to_i, [])
      batch == :fail ? ['', 'HTTP 502', Status.new(false)] : [JSON.generate(batch), '', Status.new(true)]
    end
    Shaka::Stalls::Reader.new('shakacode/shaka', runner)
  end
end
