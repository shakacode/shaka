# frozen_string_literal: true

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
    PLACEHOLDER = 'Timings appear here once the description finishes updating.'
    TIMINGS_PAGES = 20

    def self.body(identity, text) = "#{TIMINGS_MARK}\n#{identity}\n\n#{text.strip}\n"

    # One description update's timings comment. It is found or posted once the description's guards pass, so the
    # description can link it; it is filled right after the description is published, with text rendered beside
    # the description. Nothing is deleted before then: a refused update leaves its placeholder for the next update
    # to reuse, because another session may already link it. When the comment cannot be read or posted, the
    # description keeps every timing, as it did before the comment existed.
    class Run
      def initialize(warn: Kernel.method(:warn)) = @warn = warn

      # The timeline with the comment's URL, which the description renders as its Timings link.
      def prepare(github, content, timeline, pull, time_zone)
        @github = github
        @identity = PublicationText.identity(content['identity'])
        @text = TimingsDetails.comment(AgentTime.attach(timeline, pull), time_zone)
        @comment = github.timings_comment(@identity)
        @comment = nil unless @comment['html_url'].to_s.match?(PublicationLinks::REVIEW_URL)
        @comment ? timeline.merge(TimingsDetails::LINK => @comment['html_url']) : timeline.except(TimingsDetails::LINK)
      rescue Error => e
        @warn.call("shaka: timings stay in the description; the timings comment could not be prepared: #{e.message}")
        timeline.except(TimingsDetails::LINK)
      end

      # Publishes the description, then fills the comment it links and deletes this account's newer duplicates.
      def publish(github, **, &)
        published = github.description(**, &)
        filled = fill
        filled ? published.merge('timings_comment' => filled.merge('deleted' => prune)) : published
      end

      private

      # The description is already published, so a failed edit leaves the comment's last version and says why.
      def fill
        return unless @comment

        body = TimingsComment.body(@identity, @text || PLACEHOLDER)
        @github.update_timings_comment(@comment['id'], body).merge('updated' => true)
      rescue Error => e
        { 'html_url' => @comment['html_url'], 'updated' => false, 'error' => e.message }
      end

      # Duplicates come from sessions that posted at once; every session links the oldest, so the rest are unused.
      def prune
        @comment.fetch('duplicates', []).filter_map do |id|
          @github.delete_timings_comment(id) && id
        rescue Error => e
          @warn.call("shaka: a duplicate timings comment could not be deleted: #{e.message}")
          nil
        end
      end
    end

    # This account's oldest timings comment, posted with a placeholder when the pull request has none, and the ids
    # of its newer duplicates. Comments are listed again after a post, so sessions posting at once all pick the oldest.
    def timings_comment(identity)
      own = own_timings_comments
      posted = (post_timings_comment(TimingsComment.body(identity, PLACEHOLDER)) if own.empty?)
      own = (own_timings_comments + [posted]).uniq { it['id'] } if posted
      kept = own.min_by { it['id'] }
      kept.slice('id', 'html_url').merge('duplicates' => own.map { it['id'] } - [kept['id']])
    end

    def update_timings_comment(id, body)
      path = "repos/#{@repository}/issues/comments/#{positive_integer(id)}"
      confirmed(api(path, method: 'PATCH', fields: { body: publishable(body) }), body).slice('id', 'html_url')
    end

    def delete_timings_comment(id)
      capture(['gh', 'api', "repos/#{@repository}/issues/comments/#{positive_integer(id)}", '--method', 'DELETE'])
    end

    private

    def own_timings_comments
      account = viewer
      PublicComments::BoundedList.new(self, max_pages: TIMINGS_PAGES, label: 'Comment listing')
                                 .call("repos/#{@repository}/issues/#{@number}/comments")
                                 .select { it['id'].is_a?(Integer) && ours?(it, TIMINGS_MARK, account) }
    end

    def post_timings_comment(body)
      posted = confirmed(api("repos/#{@repository}/issues/#{@number}/comments", method: 'POST', fields: { body: }),
                         body)
      raise Error, 'Posted timings comment has no identifier.' unless posted['id'].is_a?(Integer)

      posted
    end
  end
end
