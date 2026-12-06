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

    # One description update's timings comment. While the pull request has none, the description is published
    # with every timing, then the comment is posted and the description is published again with its link, so a
    # refused update writes no comment. Once this account's comment exists, each update links it and edits it after
    # the description is published, unless a later update's timings are already there. When the edit fails, the
    # description is published again with every timing. A second publish happens only while the description is
    # still the one this update wrote, so it never replaces a newer update. Nothing is ever deleted: sessions posting
    # at once all link the oldest. When the comment cannot be read or posted, the description keeps every timing.
    class Run
      NEWER = 'A later update already wrote newer timings to the comment.'
      REPLACED = 'A newer description update replaced this one, so this update published nothing more.'

      def initialize(warn: Kernel.method(:warn)) = @warn = warn

      # The timeline to render, naming the comment's URL when it exists and the moment the timings are counted to.
      def prepare(github, content, timeline, pull, time_zone)
        return @rendered = false if @inline

        remember(github, content, pull)
        linked = timeline.merge('rendered_at' => @rendered_at = Time.now.utc)
        @text = text(linked, pull, time_zone)
        @comment = (readable(@comment || github.timings_comment) if @text)
        with_link(linked)
      rescue Error => e
        @warn.call("shaka: timings stay in the description; the timings comment could not be read: #{e.message}")
        @rendered = false
        @comment = @text = nil
      end

      # Publishes the description, then fills the comment it links or, on the first update, posts it and links it.
      def publish(github, **, &)
        confirm(github.description(**, &))
        return @published unless @comment || (@text && post)

        linked(github, **, &)
      rescue Error => e
        raise unless @published

        @published.merge('timings_comment' => { 'linked' => @live_linked, 'error' => e.message })
      end

      private

      # Links the comment if the description does not yet, fills it, and puts every timing back when that fails.
      def linked(github, **, &)
        again(github, **, &) unless @rendered
        return @published.merge('timings_comment' => { 'linked' => false }) unless @rendered

        filled = fill
        return @published.merge('timings_comment' => filled.merge('linked' => true)) unless filled.key?('error')

        @inline = true
        again(github, **, &)
        @published.merge('timings_comment' => filled.merge('linked' => false))
      end

      # The last description GitHub confirmed, and whether it links the comment, so a later failure reports it.
      def confirm(published)
        @live_linked = @rendered == true
        @published = published
      end

      # Publishes again only while GitHub still stores the description this update wrote, for the same revisions,
      # and nothing has changed the pull request between that check and the read the publish starts from.
      def again(github, **)
        live = github.api("repos/#{github.repository}/pulls/#{github.number}")
        raise Error, REPLACED unless live['body'] == @published['body'] && revision(live) == @revision

        confirm(github.description(**) do |pull|
          raise Error, REPLACED unless pull['updated_at'] == live['updated_at'] && revision(pull) == @revision

          yield pull
        end)
      end

      def revision(pull) = %w[head base].map { pull.to_h.dig(it, 'sha') }

      def remember(github, content, pull)
        @github = github
        @revision ||= revision(pull)
        @identity = PublicationText.identity(content['identity'])
      end

      # Records whether this render links the comment, so a later step need not search the body for the URL.
      def with_link(timeline)
        @rendered = !@comment.nil?
        @rendered ? timeline.merge(TimingsDetails::LINK => @comment['html_url']) : timeline
      end

      def usable(comment) = (comment if comment&.fetch('html_url', nil).to_s.match?(PublicationLinks::REVIEW_URL))

      # Only a comment GitHub serves is linked; reading it raises when it cannot be read.
      def readable(comment)
        comment = usable(comment)
        comment && @github.timings_comment_body(comment['id']) && comment
      end

      # An older renderer, as a rendering preview of an older head loads, makes no timings comment.
      def text(timeline, pull, time_zone)
        return unless TimingsDetails.public_method_defined?(:summary)

        TimingsDetails.comment(AgentTime.attach(timeline, pull), time_zone)
      end

      def post
        @comment = usable(@github.post_timings_comment(body))
      rescue Error => e
        @warn.call("shaka: timings stay in the description; the timings comment could not be posted: #{e.message}")
        nil
      end

      # The description is already published, so a failed edit leaves the comment's last version and says why.
      def fill
        return unless @comment
        return @comment.merge('updated' => false, 'skipped' => NEWER) if newer_there?

        @github.update_timings_comment(@comment['id'], body).merge('updated' => true)
      rescue Error => e
        @comment.merge('updated' => false, 'error' => e.message)
      end

      def body = TimingsComment.body(@identity, @text, @rendered_at)

      def newer_there?
        stored = @github.timings_comment_body(@comment['id'])[RENDERED, 1]
        stored && Time.iso8601(stored) > @rendered_at
      rescue ArgumentError
        false
      end
    end

    # This account's oldest timings comment, or nil when it has none.
    def timings_comment = own_timings_comments.min_by { it['id'] }&.slice('id', 'html_url')

    # Posts a timings comment, then lists again, so sessions posting at once all link the oldest.
    def post_timings_comment(body)
      posted = confirmed(api("repos/#{@repository}/issues/#{@number}/comments", method: 'POST', fields: { body: }),
                         body)
      raise Error, 'Posted timings comment has no identifier.' unless posted['id'].is_a?(Integer)

      (own_timings_comments + [posted]).uniq { it['id'] }.min_by { it['id'] }.slice('id', 'html_url')
    end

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
