# frozen_string_literal: true

require_relative 'test_helper'
require 'time'
require 'shaka/github/timings_comment'

# A description update writes a timings comment only when the renderer that writes the body supports it.
class TimingsCommentRunTest < Minitest::Test
  URL = 'https://github.com/owner/repo/pull/1#issuecomment-9'
  TIMELINE = { 'opened' => Time.utc(2026, 10, 18, 8), 'merged' => Time.utc(2026, 10, 18, 9), 'labels' => [] }.freeze

  # Records every call; the block stands in for the description render that calls prepare.
  class FakeGitHub
    attr_reader :calls

    def initialize(run) = (@run = run) && (@calls = [])

    def description(**)
      @calls << :description
      linked = @run.prepare(self, { 'identity' => {} }, TIMELINE, {}, nil)
      { 'body' => linked&.key?('timings_comment') ? 'linked' : 'inline' }
    end

    def timings_comment = (@calls << :list) && nil
    def post_timings_comment(_body) = (@calls << :post) && { 'id' => 9, 'html_url' => URL }
    def timings_comment_body(_id) = (@calls << :read) && ''
    def update_timings_comment(id, _body) = (@calls << :update) && { 'id' => id, 'html_url' => URL }
  end

  def publish(preview: false)
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {}, preview:)
    github = FakeGitHub.new(run)
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }
    [published, github.calls]
  end

  def test_the_first_update_publishes_inline_then_posts_the_comment
    published, calls = publish
    assert_equal %i[description list labels post], calls
    assert_equal 'inline', published['body']
    assert published.dig('timings_comment', 'posted')
  end

  def test_a_rendering_preview_writes_no_comment
    published, calls = publish(preview: true)
    assert_equal %i[description labels], calls
    assert_equal 'inline', published['body']
  end

  def test_timings_rendered_after_this_update_began_are_later_unless_dated_in_the_future
    assert later?(-30)
    refute later?(-90)
    refute later?(3600), 'a clock running ahead must not freeze the comment'
  end

  # Whether a comment stamped this many seconds from now holds timings later than an update begun a minute ago.
  def later?(offset)
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    run.instance_variable_set(:@rendered_at, Time.now.utc - 60)
    run.send(:later?, "<!-- shaka:timings-rendered #{(Time.now.utc + offset).iso8601(3)} -->")
  end

  def test_an_older_renderer_writes_no_comment
    Shaka::TimingsDetails.send(:private, :summary)
    published, calls = publish
    assert_equal %i[description labels], calls
    assert_equal 'inline', published['body']
  ensure
    Shaka::TimingsDetails.send(:public, :summary)
  end
end
