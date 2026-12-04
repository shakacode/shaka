# frozen_string_literal: true

require_relative '../error'

module Shaka
  class GitHub
    # The account this token publishes as, which decides the comments Shaka treats as its own.
    # A personal token answers GET /user. A GitHub App installation token gets 403 there, so it
    # is confirmed as one by GET /installation/repositories, which only an installation token can
    # read, and named by GraphQL `viewer`, which answers with the app's bot account, such as
    # `github-actions[bot]` for GITHUB_TOKEN.
    class PublisherLogin
      BOT = /\A[\w-]+\[bot\]\z/
      VIEWER = 'query { viewer { login } }'

      # GraphQL names a bot comment author without the [bot] suffix that REST and `viewer` report.
      def self.author(author)
        return unless author.is_a?(Hash)

        login = author['login']
        author['__typename'] == 'Bot' && login ? "#{login}[bot]" : login
      end

      # Every run of an app, and every other feature it has, posts as the same bot account, so a
      # bot's comment proves nothing about this task. Trust checks pass over its comments.
      def self.shared?(login) = login.to_s.match?(BOT)

      def initialize(github) = @github = github

      def call
        login(@github.api('user'))
      rescue Error => e
        raise unless e.http_status == 403

        installation_login(e)
      end

      private

      def installation_login(refusal)
        begin
          @github.api('installation/repositories?per_page=1')
        rescue Error
          raise refusal
        end
        name = login(@github.graphql(VIEWER)['viewer'])
        return name if name.match?(BOT)

        raise Error, "GitHub named #{name} for an installation token, which publishes only as an app's bot account."
      end

      def login(answer)
        value = answer['login'] if answer.is_a?(Hash)
        return value if value.is_a?(String) && !value.empty?

        raise Error, 'GitHub did not return the authenticated account.'
      end
    end
  end
end
