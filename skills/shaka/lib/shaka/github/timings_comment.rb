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

    # One description update's timings comment. The description is validated first, then this account's oldest
    # timings comment is found or posted with a placeholder, so the description can link it. Once the description
    # is published, the comment is filled with text rendered at the same moment as the description, unless a newer
    # update has replaced the description since. Nothing is ever deleted: another session may already link any of
    # this account's timings comments. When the comment cannot be read or posted, the description keeps every
    # timing, as it did before the comment existed.
    class Run
      NEWER = 'A newer description update replaced this one; that update fills the comment.'

      def initialize(warn: Kernel.method(:warn)) = @warn = warn

      # The timeline to render beside the comment, naming its URL and the moment both are rendered at.
      def prepare(github, content, timeline, pull, time_zone)
        @github = github
        @identity = PublicationText.identity(content['identity'])
        linked = timeline.merge('rendered_at' => Time.now.utc)
        @text = TimingsDetails.comment(AgentTime.attach(linked, pull), time_zone)
        @comment = usable(github.timings_comment(@identity))
        linked.merge(TimingsDetails::LINK => @comment['html_url']) if @comment
      rescue Error => e
        @warn.call("shaka: timings stay in the description; the timings comment could not be prepared: #{e.message}")
        @comment = nil
      end

      # Publishes the description, then fills the comment it links.
      def publish(github, **, &)
        published = github.description(**, &)
        filled = fill(published)
        filled ? published.merge('timings_comment' => filled) : published
      end

      private

      def usable(comment) = (comment if comment['html_url'].to_s.match?(PublicationLinks::REVIEW_URL))

      # The description is already published, so a failed edit leaves the comment's last version and says why.
      def fill(published)
        return unless @comment
        return @comment.merge('updated' => false, 'skipped' => NEWER) if replaced?(published)

        @github.update_timings_comment(@comment['id'], TimingsComment.body(@identity, @text || PLACEHOLDER))
               .merge('updated' => true)
      rescue Error => e
        @comment.merge('updated' => false, 'error' => e.message)
      end

      def replaced?(published)
        live = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")['body']
        Publishing.managed_region(live) != Publishing.managed_region(published['body'])
      end
    end

    # This account's oldest timings comment, posted with a placeholder when the pull request has none. Comments are
    # listed again after a post, so sessions posting at once all link the oldest; the others stay unused.
    def timings_comment(identity)
      own = own_timings_comments
      posted = (post_timings_comment(TimingsComment.body(identity, PLACEHOLDER)) if own.empty?)
      own = (own_timings_comments + [posted]).uniq { it['id'] } if posted
      own.min_by { it['id'] }.slice('id', 'html_url')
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
  end
end
