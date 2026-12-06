# frozen_string_literal: true

require 'time'
require_relative '../error'
require_relative '../public_comments/bounded_list'
require_relative '../publication/agent_time'
require_relative '../publication/links'
require_relative '../publication/text'
require_relative '../publication/timings_details'

module Shaka
  # Keeps one timings comment on a pull request, which the description links. The comment is posted once
  # and edited in place afterwards, so its link never changes and an update notifies no one.
  module TimingsComment
    TIMINGS_MARK = '<!-- shaka:timings -->'
    RENDERED = /^<!-- shaka:timings-rendered (\S+) -->$/
    TIMINGS_PAGES = 20

    def self.body(identity, text, rendered_at)
      "#{TIMINGS_MARK}\n#{identity}\n\n#{text.strip}\n\n<!-- shaka:timings-rendered #{rendered_at.utc.iso8601(3)} -->\n"
    end

    # One description update's timings comment, with one description write per update. When this account already
    # has a timings comment, the comment is edited with the new timings first and the description then links it;
    # when the edit fails, the description keeps every timing instead. On a pull request's first update the
    # description keeps every timing and the comment is posted once that description is published, so a refused
    # update posts nothing and the next update links the comment. Nothing is ever deleted: sessions posting at once
    # all link the oldest from then on.
    class Run
      NEWER = 'A later update already wrote newer timings to the comment.'
      UNMARKED = 'The timings comment no longer carries its marker, so it is left alone.'

      # A rendering preview checks a head's renderers inside the installed helper, so it writes no comment.
      def initialize(warn: Kernel.method(:warn), preview: false)
        @warn = warn
        @preview = preview
      end

      # The timeline to render: with the comment's URL once the comment holds these timings, otherwise unchanged.
      def prepare(github, content, timeline, pull, time_zone)
        @github = github
        @identity = PublicationText.identity(content['identity'])
        linked = timeline.merge('rendered_at' => @rendered_at = Time.now.utc)
        @text = text(linked, pull, time_zone)
        @comment = (usable(github.timings_comment) if @text)
        @comment ? link(linked) : linked
      rescue Error => e
        unprepared(e, timeline)
      end

      # Publishes the description, then posts the timings comment when the pull request has none yet.
      def publish(github, **, &)
        published = github.description(**, &)
        return published.merge('timings_comment' => @filled) if @filled
        return published unless @text && !@comment

        posted = post
        posted ? published.merge('timings_comment' => posted.merge('posted' => true, 'linked' => false)) : published
      end

      private

      def link(timeline)
        @filled = fill.merge('linked' => true)
        timeline.merge(TimingsDetails::LINK => @comment['html_url'])
      end

      def unprepared(error, timeline)
        @warn.call("shaka: timings stay in the description; the timings comment could not be updated: #{error.message}")
        @filled = { 'linked' => false, 'error' => error.message } if @comment
        @comment = @text = nil
        timeline
      end

      def usable(comment) = (comment if comment&.fetch('html_url', nil).to_s.match?(PublicationLinks::REVIEW_URL))

      # An older renderer, as a rendering preview of an older head loads, makes no timings comment.
      def text(timeline, pull, time_zone)
        return if @preview || !TimingsDetails.public_method_defined?(:summary)

        TimingsDetails.comment(AgentTime.attach(timeline, pull), time_zone)
      end

      def post
        usable(@github.post_timings_comment(body))
      rescue Error => e
        @warn.call("shaka: the timings comment could not be posted; the next update tries again: #{e.message}")
        nil
      end

      # Reads the comment right before editing it, so a comment whose marker was removed, or that already holds
      # later timings, is left alone.
      def fill
        @github.verify_timings_rendering(body)
        stored = @github.timings_comment_body(@comment['id'])
        raise Error, UNMARKED unless stored.start_with?(TIMINGS_MARK)
        return @comment.merge('updated' => false, 'skipped' => NEWER) if newer?(stored)

        @github.update_timings_comment(@comment['id'], body).merge('updated' => true)
      end

      def body = TimingsComment.body(@identity, @text, @rendered_at)

      def newer?(stored)
        time = stored[RENDERED, 1]
        time && Time.iso8601(time) > @rendered_at
      rescue ArgumentError
        false
      end
    end

    # This account's oldest timings comment, or nil when it has none.
    def timings_comment = own_timings_comments.min_by { it['id'] }&.slice('id', 'html_url')

    # Posts a timings comment, then lists again, so sessions posting at once all link the oldest. Like the
    # description, the comment passes GitHub's rendering check before it is written.
    def post_timings_comment(body)
      verify_rendering(body)
      posted = confirmed(api("repos/#{@repository}/issues/#{@number}/comments", method: 'POST', fields: { body: }),
                         body)
      raise Error, 'Posted timings comment has no identifier.' unless posted['id'].is_a?(Integer)

      (own_timings_comments + [posted]).uniq { it['id'] }.min_by { it['id'] }.slice('id', 'html_url')
    end

    # Edits check rendering before their last read of the comment, so that read stays right before the edit.
    def verify_timings_rendering(body) = verify_rendering(body)

    def timings_comment_body(id) = api("repos/#{@repository}/issues/comments/#{positive_integer(id)}")['body'].to_s

    def update_timings_comment(id, body)
      path = "repos/#{@repository}/issues/comments/#{positive_integer(id)}"
      confirmed(api(path, method: 'PATCH', fields: { body: publishable(body) }), body).slice('id', 'html_url')
    end

    private

    def own_timings_comments
      account = viewer
      PublicComments::BoundedList.new(self, max_pages: TIMINGS_PAGES, label: 'Comment listing')
                                 .call("repos/#{@repository}/issues/#{@number}/comments")
                                 .select { it['id'].is_a?(Integer) && ours?(it, TIMINGS_MARK, account) }
    end
  end
end
