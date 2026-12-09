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
      stamp_existing if @written_before_render
      linked = @run.prepare(self, { 'identity' => {} }, TIMELINE, {}, nil)
      { 'body' => linked&.key?('timings_comment') ? 'linked' : 'inline' }
    end

    # A comment another update wrote after this one began but before it rendered, as a stalled update meets it.
    def later!
      @written_before_render = true
    end

    def stamp_existing
      sleep 0.01
      stamp = "<!-- shaka:timings-rendered #{Time.now.utc.iso8601(3)} -->"
      @existing = { 'id' => 9, 'html_url' => URL, 'body' => "#{Shaka::TimingsComment::TIMINGS_MARK}\n#{stamp}" }
      sleep 0.01
    end

    def timings_comment = (@calls << :list) && (@broken ? raise(NoMethodError, 'unexpected listing') : @existing)

    def broken! = (@broken = true)

    def fixed!(existing)
      @broken = false
      @existing = existing
    end

    def verify_timings_rendering(_body) = (@calls << :render) && ''

    def post_timings_comment(_body)
      @calls << :post
      raise Errno::EMFILE if @post_fails

      { 'id' => 9, 'html_url' => URL }
    end

    def post_fails! = (@post_fails = true)
    def check_description_structure(_pull) = ''
    def timings_comment_body(_id) = (@calls << :read) && @existing.to_h.fetch('body', '')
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

  # The timeline carried nothing from a comment it could not list, so this update must not replace that comment's
  # timings, even when a second listing would find it.
  def test_a_failed_listing_before_the_render_edits_and_posts_nothing
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    github = FakeGitHub.new(run)
    github.broken!
    assert_nil run.lookup(github)
    github.fixed!({ 'id' => 9, 'html_url' => URL, 'body' => Shaka::TimingsComment::TIMINGS_MARK })
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }

    assert_equal %i[list description labels], github.calls
    assert_equal 'inline', published['body']
  end

  def test_a_rendering_preview_writes_no_comment
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {}, preview: true)
    run.lookup(github = FakeGitHub.new(run))
    assert_equal %i[list], github.calls, 'a preview reads the comment the timings carry from'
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
    run.instance_variable_set(:@began, Time.now.utc - 60)
    run.send(:later?, "<!-- shaka:timings-rendered #{(Time.now.utc + offset).iso8601(3)} -->")
  end

  # Linking it would leave this update's own timings saved nowhere, so they stay inline for the next update to merge.
  def test_a_comment_from_an_update_that_began_later_is_left_alone_and_every_timing_stays_inline
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    github = FakeGitHub.new(run)
    github.later!
    published = run.publish(github)

    assert_equal 'inline', published['body']
    refute_includes github.calls, :update
    assert_equal Shaka::TimingsComment::Run::NEWER, published.dig('timings_comment', 'error')
    assert_nil run.linked_text
  end

  def test_an_unexpected_listing_keeps_every_timing_inline_and_posts_nothing
    warnings = []
    run = Shaka::TimingsComment::Run.new(warn: ->(message) { warnings << message })
    github = FakeGitHub.new(run)
    github.broken!
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }

    assert_equal 'inline', published['body']
    assert_equal %i[description list labels], github.calls
    assert_match(/timings stay in the description/, warnings.join)
  end

  def test_a_failed_post_after_publication_only_warns
    warnings = []
    run = Shaka::TimingsComment::Run.new(warn: ->(message) { warnings << message })
    github = FakeGitHub.new(run)
    github.post_fails!
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }

    refute published.key?('timings_comment')
    assert_match(/could not be posted/, warnings.join)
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
