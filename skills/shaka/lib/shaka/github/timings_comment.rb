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

    KEY = 'timings_comment'

    def self.body(identity, text) = "#{TIMINGS_MARK}\n#{identity}\n\n#{text.strip}\n"

    # One description update's timings comment: found or posted before the description renders, so the
    # description can link it, and filled once the description is published. When the comment cannot be
    # read or posted, the description keeps every timing, as it did before the comment existed.
    class Run
      def initialize(warn: Kernel.method(:warn)) = @warn = warn

      def prepare(github, content)
        @github = github
        @identity = PublicationText.identity(content['identity'])
        comment = github.timings_comment(@identity)
        return content.except(KEY) unless comment['html_url'].to_s.match?(PublicationLinks::REVIEW_URL)

        @comment = comment
        content.merge(KEY => comment['html_url'])
      rescue Error => e
        @warn.call("shaka: timings stay in the description; the timings comment could not be prepared: #{e.message}")
        content.except(KEY)
      end

      # The timeline the description rendered, with the sessions' carried agent time it joined.
      def rendered(timeline, pull, time_zone)
        @timeline = AgentTime.attach(timeline, pull)
        @time_zone = time_zone
      end

      # The description is already published, so a failed edit leaves the comment's last version and says why.
      def fill
        return unless @comment

        text = TimingsDetails.comment(@timeline, @time_zone) || PLACEHOLDER
        @github.update_timings_comment(@comment['id'], TimingsComment.body(@identity, text)).merge('updated' => true)
      rescue Error => e
        { 'html_url' => @comment['html_url'], 'updated' => false, 'error' => e.message }
      end
    end

    # This account's timings comment, posted with a placeholder when the pull request has none. Two
    # sessions that post at once leave two comments; the oldest is kept and the rest are deleted, so
    # every later update edits the same one.
    def timings_comment(identity)
      own = own_timings_comments
      kept = own.min_by { it['id'] } || post_timings_comment(TimingsComment.body(identity, PLACEHOLDER))
      own.reject { it['id'] == kept['id'] }.each { delete_timings_comment(it['id']) }
      kept.slice('id', 'html_url')
    end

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

    def post_timings_comment(body)
      posted = confirmed(api("repos/#{@repository}/issues/#{@number}/comments", method: 'POST', fields: { body: }),
                         body)
      raise Error, 'Posted timings comment has no identifier.' unless posted['id'].is_a?(Integer)

      posted
    end

    def delete_timings_comment(id)
      capture(['gh', 'api', "repos/#{@repository}/issues/comments/#{positive_integer(id)}", '--method', 'DELETE'])
    end
  end
end
