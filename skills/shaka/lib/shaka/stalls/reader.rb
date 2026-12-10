# frozen_string_literal: true

require 'json'
require_relative '../error'

module Shaka
  class Stalls
    # Reads every open PR with the fields the scan needs, and each PR's whole comment history, so an older
    # agent comment edited recently is never out of sight.
    class Reader
      PAGE = 25
      PER_PAGE = 100
      # The same bound the reply reader uses: 2,000 review comments.
      REVIEW_PAGES = 20
      COMMENT_FIELDS = 'body createdAt lastEditedAt authorAssociation author { __typename login }'
      CHECK_FIELDS = 'state contexts(first: 100) { pageInfo { hasNextPage } ' \
                     'nodes { ... on CheckRun { status } ... on StatusContext { state } } }'
      PULLS = <<~GRAPHQL.freeze
        query($owner: String!, $name: String!, $after: String) {
          repository(owner: $owner, name: $name) {
            pullRequests(states: OPEN, first: #{PAGE}, after: $after) {
              pageInfo { hasNextPage endCursor }
              nodes {
                number url isCrossRepository body createdAt lastEditedAt editor { __typename }
                commits(last: 1) { nodes { commit { committedDate statusCheckRollup { #{CHECK_FIELDS} } } } }
                comments(last: 100) { pageInfo { hasPreviousPage startCursor } nodes { #{COMMENT_FIELDS} } }
              }
            }
          }
        }
      GRAPHQL
      COMMENTS = <<~GRAPHQL.freeze
        query($owner: String!, $name: String!, $number: Int!, $before: String) {
          repository(owner: $owner, name: $name) {
            pullRequest(number: $number) {
              comments(last: 100, before: $before) {
                pageInfo { hasPreviousPage startCursor } nodes { #{COMMENT_FIELDS} }
              }
            }
          }
        }
      GRAPHQL

      def initialize(repository, runner)
        @owner, @name = repository.split('/')
        @runner = runner
      end

      def pulls
        pulls = []
        after = nil
        loop do
          page = query(PULLS, after:).dig('repository', 'pullRequests')
          raise Error, 'GitHub returned no pull request list.' unless page

          pulls.concat(page.fetch('nodes').map { with_all_comments(it) })
          return pulls unless page.dig('pageInfo', 'hasNextPage')

          after = page.dig('pageInfo', 'endCursor')
        end
      end

      # Adds the PR's review-thread comments, where agents answer inline review, to its comments. Only a PR the
      # scan judges needs them. A failed read marks the history incomplete, as an unread comment page does.
      # A failed or oversized read sets reviewsIncomplete, which withholds an alert but, unlike an unread
      # conversation page, cannot hide an earlier alert, since alerts are conversation comments.
      def with_review_comments(pull)
        rows = review_rows(pull['number'])
        return pull.merge('reviewsIncomplete' => true) unless rows

        nodes = pull.dig('comments', 'nodes').to_a + rows.map { review_comment(it) }
        pull.merge('comments' => pull.fetch('comments', {}).merge('nodes' => nodes))
      end

      private

      # Explicit pages, as the reply reader uses, since older gh releases lack --slurp.
      # Nil when a page fails, or when the last allowed page is still full.
      def review_rows(number)
        rows = []
        (1..REVIEW_PAGES).each do |page|
          batch = review_page(number, page)
          return nil unless batch.is_a?(Array)

          rows.concat(batch)
          return rows if batch.size < PER_PAGE
        end
        nil
      end

      def review_page(number, page)
        path = "repos/#{@owner}/#{@name}/pulls/#{number}/comments?per_page=#{PER_PAGE}&page=#{page}"
        out, _err, status = @runner.call(['gh', 'api', path], '')
        JSON.parse(out) if status.success?
      rescue JSON::ParserError
        nil
      end

      # The REST shape of a review comment, in the GraphQL comment shape the scan reads.
      def review_comment(comment)
        { 'body' => comment['body'], 'createdAt' => comment['created_at'], 'lastEditedAt' => comment['updated_at'],
          'authorAssociation' => comment['author_association'],
          'author' => { '__typename' => comment.dig('user', 'type') == 'Bot' ? 'Bot' : 'User',
                        'login' => comment.dig('user', 'login') } }
      end

      # A fork is never judged or posted on, so its older comments are never needed. A failed read keeps the
      # comments already read and marks the history incomplete, so one PR cannot cost the others their report.
      def with_all_comments(pull)
        return pull if pull['isCrossRepository']

        connection = pull.fetch('comments')
        while connection.dig('pageInfo', 'hasPreviousPage')
          older = older_comments(pull, connection)
          return pull.merge('comments' => connection, 'commentsIncomplete' => true) unless older

          connection = { 'pageInfo' => older['pageInfo'], 'nodes' => older['nodes'] + connection['nodes'] }
        end
        pull.merge('comments' => connection)
      end

      def older_comments(pull, connection)
        query(COMMENTS, number: pull['number'], before: connection.dig('pageInfo', 'startCursor'))
          .dig('repository', 'pullRequest', 'comments')
      rescue Error, JSON::ParserError
        nil
      end

      def query(text, **variables)
        input = JSON.generate(query: text, variables: { owner: @owner, name: @name, **variables })
        out, err, status = @runner.call(['gh', 'api', 'graphql', '--input', '-'], input)
        raise Error, "GitHub GraphQL failed: #{err.strip}" unless status.success?

        response = JSON.parse(out)
        raise Error, 'GitHub GraphQL returned errors.' if response['errors'] || !response['data'].is_a?(Hash)

        response['data']
      end
    end
  end
end
